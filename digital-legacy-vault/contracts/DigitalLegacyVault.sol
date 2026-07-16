// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * @title DigitalLegacyVault
 * @notice Holds an owner's ETH (and optionally can be extended to ERC20/721)
 *         and releases it to a designated beneficiary when the owner is
 *         confirmed unreachable, subject to guardian consensus, a grace
 *         period, a fallback timeout, and an emergency pause switch.
 *
 * Feature summary:
 *  1. Guardian Consensus (2-of-3)  -> prevents a single false trigger
 *  2. Grace Period                -> owner can cancel before funds move
 *  3. Fallback Timeout            -> works even if all guardians vanish
 *  4. Emergency Pause             -> freezes all state-changing actions
 */
contract DigitalLegacyVault {
    // ---------------------------------------------------------------
    // Roles / State
    // ---------------------------------------------------------------

    address public owner;
    address public beneficiary;

    address[3] public guardians;
    mapping(address => bool) public isGuardian;

    // Guardian voting state for the CURRENT release request
    mapping(address => bool) public hasVoted;
    uint8 public voteCount;
    address[] private votersThisRound; // to reset mapping cheaply

    // Release request / grace period
    uint256 public releaseRequestedAt; // 0 = no active request
    uint256 public gracePeriod;        // e.g. 7 days

    // Fallback timeout (dead-man's switch)
    uint256 public lastCheckIn;
    uint256 public inactivityPeriod;   // e.g. 180 days

    // Emergency pause
    bool public paused;

    // Simple reentrancy guard
    bool private locked;

    // ---------------------------------------------------------------
    // Events
    // ---------------------------------------------------------------

    event CheckedIn(address indexed owner, uint256 timestamp);
    event GuardianVoted(address indexed guardian, uint8 voteCount);
    event ReleaseRequested(uint256 requestedAt, uint256 releasableAt, string reason);
    event ReleaseCancelled(address indexed by, uint256 timestamp);
    event FundsReleased(address indexed beneficiary, uint256 amount, uint256 timestamp);
    event EmergencyPaused(address indexed by, uint256 timestamp);
    event EmergencyUnpaused(address indexed by, uint256 timestamp);
    event Deposited(address indexed from, uint256 amount);
    event BeneficiaryUpdated(address indexed oldBeneficiary, address indexed newBeneficiary);
    event GuardianReplaced(address indexed oldGuardian, address indexed newGuardian);

    // ---------------------------------------------------------------
    // Modifiers
    // ---------------------------------------------------------------

    modifier onlyOwner() {
        require(msg.sender == owner, "Vault: caller is not owner");
        _;
    }

    modifier onlyGuardian() {
        require(isGuardian[msg.sender], "Vault: caller is not a guardian");
        _;
    }

    modifier onlyOwnerOrGuardian() {
        require(msg.sender == owner || isGuardian[msg.sender], "Vault: not authorized");
        _;
    }

    modifier notPaused() {
        require(!paused, "Vault: contract is paused");
        _;
    }

    modifier noReentrancy() {
        require(!locked, "Vault: reentrant call");
        locked = true;
        _;
        locked = false;
    }

    // ---------------------------------------------------------------
    // Constructor
    // ---------------------------------------------------------------

    constructor(
        address _beneficiary,
        address[3] memory _guardians,
        uint256 _gracePeriod,
        uint256 _inactivityPeriod
    ) payable {
        require(_beneficiary != address(0), "Vault: beneficiary is zero address");
        require(_gracePeriod > 0, "Vault: grace period must be > 0");
        require(_inactivityPeriod > 0, "Vault: inactivity period must be > 0");

        for (uint8 i = 0; i < 3; i++) {
            address g = _guardians[i];
            require(g != address(0), "Vault: guardian is zero address");
            require(g != _beneficiary, "Vault: guardian cannot be beneficiary");
            require(!isGuardian[g], "Vault: duplicate guardian");
            isGuardian[g] = true;
        }

        owner = msg.sender;
        beneficiary = _beneficiary;
        guardians = _guardians;
        gracePeriod = _gracePeriod;
        inactivityPeriod = _inactivityPeriod;
        lastCheckIn = block.timestamp;

        if (msg.value > 0) {
            emit Deposited(msg.sender, msg.value);
        }
    }

    // ---------------------------------------------------------------
    // Deposits
    // ---------------------------------------------------------------

    receive() external payable {
        emit Deposited(msg.sender, msg.value);
    }

    // ---------------------------------------------------------------
    // 1. Guardian Consensus (2-of-3)
    // ---------------------------------------------------------------

    /// @notice A guardian votes to request release of funds to the beneficiary.
    /// Once 2 of 3 guardians have voted, the grace period begins automatically.
    function voteToRelease() external onlyGuardian notPaused {
        require(!hasVoted[msg.sender], "Vault: guardian already voted this round");
        require(releaseRequestedAt == 0, "Vault: release already requested");

        hasVoted[msg.sender] = true;
        votersThisRound.push(msg.sender);
        voteCount++;

        emit GuardianVoted(msg.sender, voteCount);

        if (voteCount >= 2) {
            _startGracePeriod("guardian_consensus");
        }
    }

    // ---------------------------------------------------------------
    // 2. Grace Period
    // ---------------------------------------------------------------

    function _startGracePeriod(string memory reason) internal {
        releaseRequestedAt = block.timestamp;
        emit ReleaseRequested(releaseRequestedAt, releaseRequestedAt + gracePeriod, reason);
    }

    /// @notice Owner proves they are alive/active and cancels a pending release.
    /// Also resets guardian votes and refreshes the check-in timestamp.
    function cancelRelease() external onlyOwner notPaused {
        require(releaseRequestedAt != 0, "Vault: no active release request");
        _resetReleaseState();
        lastCheckIn = block.timestamp;
        emit ReleaseCancelled(msg.sender, block.timestamp);
        emit CheckedIn(msg.sender, block.timestamp);
    }

    function _resetReleaseState() internal {
        releaseRequestedAt = 0;
        voteCount = 0;
        for (uint256 i = 0; i < votersThisRound.length; i++) {
            hasVoted[votersThisRound[i]] = false;
        }
        delete votersThisRound;
    }

    /// @notice Anyone can call this once the grace period has elapsed;
    /// funds move only to the fixed beneficiary address.
    function executeRelease() external notPaused noReentrancy {
        require(releaseRequestedAt != 0, "Vault: release not requested");
        require(
            block.timestamp >= releaseRequestedAt + gracePeriod,
            "Vault: grace period still active"
        );

        uint256 amount = address(this).balance;
        _resetReleaseState();

        (bool success, ) = payable(beneficiary).call{value: amount}("");
        require(success, "Vault: transfer failed");

        emit FundsReleased(beneficiary, amount, block.timestamp);
    }

    // ---------------------------------------------------------------
    // 3. Fallback Timeout (dead-man's switch, works with 0 guardians)
    // ---------------------------------------------------------------

    /// @notice Owner calls periodically to prove they're still active.
    function checkIn() external onlyOwner notPaused {
        lastCheckIn = block.timestamp;
        // A check-in also cancels any pending release, since it proves
        // the owner is alive and reachable.
        if (releaseRequestedAt != 0) {
            _resetReleaseState();
            emit ReleaseCancelled(msg.sender, block.timestamp);
        }
        emit CheckedIn(msg.sender, block.timestamp);
    }

    /// @notice Anyone can trigger this if the owner has gone silent for
    /// longer than `inactivityPeriod`, even if no guardian ever votes
    /// (e.g. all guardians lost their keys or are unreachable).
    function triggerFallback() external notPaused {
        require(
            block.timestamp >= lastCheckIn + inactivityPeriod,
            "Vault: owner still within active period"
        );
        require(releaseRequestedAt == 0, "Vault: release already requested");
        _startGracePeriod("fallback_timeout");
    }

    // ---------------------------------------------------------------
    // 4. Emergency Pause
    // ---------------------------------------------------------------

    /// @notice Owner OR any single guardian can pause instantly (fail-safe:
    /// easy to trigger to stop a suspicious/compromised sequence).
    function emergencyPause() external onlyOwnerOrGuardian {
        require(!paused, "Vault: already paused");
        paused = true;
        emit EmergencyPaused(msg.sender, block.timestamp);
    }

    /// @notice Only the owner can unpause (hard to reverse, so a malicious
    /// guardian can't pause-then-unpause to grief the owner, and a
    /// compromised session can't casually lift a legitimate freeze).
    function unpause() external onlyOwner {
        require(paused, "Vault: not paused");
        paused = false;
        emit EmergencyUnpaused(msg.sender, block.timestamp);
    }

    // ---------------------------------------------------------------
    // Admin / configuration (owner only, disabled while paused)
    // ---------------------------------------------------------------

    function updateBeneficiary(address _newBeneficiary) external onlyOwner notPaused {
        require(_newBeneficiary != address(0), "Vault: zero address");
        require(!isGuardian[_newBeneficiary], "Vault: beneficiary cannot be a guardian");
        emit BeneficiaryUpdated(beneficiary, _newBeneficiary);
        beneficiary = _newBeneficiary;
    }

    function replaceGuardian(address _oldGuardian, address _newGuardian) external onlyOwner notPaused {
        require(isGuardian[_oldGuardian], "Vault: not a current guardian");
        require(_newGuardian != address(0), "Vault: zero address");
        require(!isGuardian[_newGuardian], "Vault: already a guardian");
        require(_newGuardian != beneficiary, "Vault: guardian cannot be beneficiary");
        require(releaseRequestedAt == 0, "Vault: cannot replace during active release");

        isGuardian[_oldGuardian] = false;
        isGuardian[_newGuardian] = true;
        for (uint8 i = 0; i < 3; i++) {
            if (guardians[i] == _oldGuardian) {
                guardians[i] = _newGuardian;
                break;
            }
        }
        emit GuardianReplaced(_oldGuardian, _newGuardian);
    }

    // ---------------------------------------------------------------
    // View helpers
    // ---------------------------------------------------------------

    function getGuardians() external view returns (address[3] memory) {
        return guardians;
    }

    function timeUntilFallback() external view returns (uint256) {
        uint256 deadline = lastCheckIn + inactivityPeriod;
        if (block.timestamp >= deadline) return 0;
        return deadline - block.timestamp;
    }

    function timeUntilReleasable() external view returns (uint256) {
        if (releaseRequestedAt == 0) return type(uint256).max; // no active request
        uint256 deadline = releaseRequestedAt + gracePeriod;
        if (block.timestamp >= deadline) return 0;
        return deadline - block.timestamp;
    }

    function vaultBalance() external view returns (uint256) {
        return address(this).balance;
    }
}
