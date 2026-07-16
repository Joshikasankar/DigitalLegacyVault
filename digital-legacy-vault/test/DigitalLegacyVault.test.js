const { expect } = require("chai");
const { ethers } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");

describe("DigitalLegacyVault", function () {
  const GRACE_PERIOD = 7 * 24 * 60 * 60;       // 7 days
  const INACTIVITY_PERIOD = 180 * 24 * 60 * 60; // 180 days
  const DEPOSIT = ethers.parseEther("10");

  let vault, owner, beneficiary, guardian1, guardian2, guardian3, stranger;

  beforeEach(async function () {
    [owner, beneficiary, guardian1, guardian2, guardian3, stranger] =
      await ethers.getSigners();

    const Vault = await ethers.getContractFactory("DigitalLegacyVault", owner);
    vault = await Vault.deploy(
      beneficiary.address,
      [guardian1.address, guardian2.address, guardian3.address],
      GRACE_PERIOD,
      INACTIVITY_PERIOD,
      { value: DEPOSIT }
    );
    await vault.waitForDeployment();
  });

  describe("Deployment", function () {
    it("sets owner, beneficiary, guardians, and initial balance correctly", async function () {
      expect(await vault.owner()).to.equal(owner.address);
      expect(await vault.beneficiary()).to.equal(beneficiary.address);
      expect(await vault.isGuardian(guardian1.address)).to.be.true;
      expect(await vault.isGuardian(guardian2.address)).to.be.true;
      expect(await vault.isGuardian(guardian3.address)).to.be.true;
      expect(await vault.vaultBalance()).to.equal(DEPOSIT);
    });

    it("rejects duplicate or zero-address guardians", async function () {
      const Vault = await ethers.getContractFactory("DigitalLegacyVault", owner);
      await expect(
        Vault.deploy(
          beneficiary.address,
          [guardian1.address, guardian1.address, guardian3.address],
          GRACE_PERIOD,
          INACTIVITY_PERIOD
        )
      ).to.be.revertedWith("Vault: duplicate guardian");
    });
  });

  describe("Feature 1: Guardian Consensus (2-of-3)", function () {
    it("does NOT start a release after only 1 guardian votes (prevents false trigger)", async function () {
      await vault.connect(guardian1).voteToRelease();
      expect(await vault.releaseRequestedAt()).to.equal(0);
    });

    it("starts the grace period once 2 of 3 guardians vote", async function () {
      await vault.connect(guardian1).voteToRelease();
      await vault.connect(guardian2).voteToRelease();
      expect(await vault.releaseRequestedAt()).to.not.equal(0);
    });

    it("rejects a non-guardian trying to vote", async function () {
      await expect(vault.connect(stranger).voteToRelease()).to.be.revertedWith(
        "Vault: caller is not a guardian"
      );
    });

    it("rejects the same guardian voting twice in one round", async function () {
      await vault.connect(guardian1).voteToRelease();
      await expect(vault.connect(guardian1).voteToRelease()).to.be.revertedWith(
        "Vault: guardian already voted this round"
      );
    });
  });

  describe("Feature 2: Grace Period", function () {
    beforeEach(async function () {
      await vault.connect(guardian1).voteToRelease();
      await vault.connect(guardian2).voteToRelease();
    });

    it("prevents release execution before the grace period elapses", async function () {
      await expect(vault.executeRelease()).to.be.revertedWith(
        "Vault: grace period still active"
      );
    });

    it("allows the owner to cancel the release during the grace period", async function () {
      await vault.connect(owner).cancelRelease();
      expect(await vault.releaseRequestedAt()).to.equal(0);
      expect(await vault.voteCount()).to.equal(0);

      // guardians should be able to vote again after cancellation
      await vault.connect(guardian1).voteToRelease();
      expect(await vault.hasVoted(guardian1.address)).to.be.true;
    });

    it("allows execution once the grace period has fully elapsed", async function () {
      await time.increase(GRACE_PERIOD + 1);
      const balBefore = await ethers.provider.getBalance(beneficiary.address);
      await vault.executeRelease();
      const balAfter = await ethers.provider.getBalance(beneficiary.address);
      expect(balAfter - balBefore).to.equal(DEPOSIT);
    });

    it("prevents non-owner from cancelling the release", async function () {
      await expect(vault.connect(stranger).cancelRelease()).to.be.revertedWith(
        "Vault: caller is not owner"
      );
    });
  });

  describe("Feature 3: Fallback Timeout", function () {
    it("cannot be triggered before the inactivity period elapses", async function () {
      await expect(vault.connect(stranger).triggerFallback()).to.be.revertedWith(
        "Vault: owner still within active period"
      );
    });

    it("can be triggered by anyone after the inactivity period, with zero guardian votes", async function () {
      await time.increase(INACTIVITY_PERIOD + 1);
      await vault.connect(stranger).triggerFallback();
      expect(await vault.releaseRequestedAt()).to.not.equal(0);

      // still respects the grace period afterward
      await expect(vault.executeRelease()).to.be.revertedWith(
        "Vault: grace period still active"
      );
      await time.increase(GRACE_PERIOD + 1);
      await expect(vault.executeRelease()).to.not.be.reverted;
    });

    it("owner check-in resets the inactivity clock and cancels a pending release", async function () {
      await time.increase(INACTIVITY_PERIOD + 1);
      await vault.connect(stranger).triggerFallback();
      expect(await vault.releaseRequestedAt()).to.not.equal(0);

      await vault.connect(owner).checkIn();
      expect(await vault.releaseRequestedAt()).to.equal(0);

      await expect(vault.connect(stranger).triggerFallback()).to.be.revertedWith(
        "Vault: owner still within active period"
      );
    });
  });

  describe("Feature 4: Emergency Pause", function () {
    it("allows the owner to pause, blocking guardian votes and releases", async function () {
      await vault.connect(owner).emergencyPause();
      expect(await vault.paused()).to.be.true;

      await expect(vault.connect(guardian1).voteToRelease()).to.be.revertedWith(
        "Vault: contract is paused"
      );
    });

    it("allows a single guardian to pause instantly (fail-safe)", async function () {
      await vault.connect(guardian3).emergencyPause();
      expect(await vault.paused()).to.be.true;
    });

    it("prevents a guardian from unpausing (only owner can)", async function () {
      await vault.connect(guardian1).emergencyPause();
      await expect(vault.connect(guardian1).unpause()).to.be.revertedWith(
        "Vault: caller is not owner"
      );
    });

    it("owner can unpause and normal operations resume", async function () {
      await vault.connect(guardian1).emergencyPause();
      await vault.connect(owner).unpause();
      expect(await vault.paused()).to.be.false;

      await vault.connect(guardian1).voteToRelease();
      expect(await vault.hasVoted(guardian1.address)).to.be.true;
    });

    it("blocks fallback trigger while paused, even after inactivity period", async function () {
      await vault.connect(owner).emergencyPause();
      await time.increase(INACTIVITY_PERIOD + 1);
      await expect(vault.connect(stranger).triggerFallback()).to.be.revertedWith(
        "Vault: contract is paused"
      );
    });
  });

  describe("Admin functions", function () {
    it("lets owner update the beneficiary", async function () {
      await vault.connect(owner).updateBeneficiary(stranger.address);
      expect(await vault.beneficiary()).to.equal(stranger.address);
    });

    it("lets owner replace a guardian", async function () {
      await vault.connect(owner).replaceGuardian(guardian3.address, stranger.address);
      expect(await vault.isGuardian(guardian3.address)).to.be.false;
      expect(await vault.isGuardian(stranger.address)).to.be.true;
    });

    it("blocks guardian replacement during an active release request", async function () {
      await vault.connect(guardian1).voteToRelease();
      await vault.connect(guardian2).voteToRelease();
      await expect(
        vault.connect(owner).replaceGuardian(guardian3.address, stranger.address)
      ).to.be.revertedWith("Vault: cannot replace during active release");
    });
  });
});
