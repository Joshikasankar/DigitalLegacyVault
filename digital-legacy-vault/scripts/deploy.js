const { ethers } = require("hardhat");

async function main() {
  const BENEFICIARY_ADDRESS = "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266";
  const GUARDIANS = [
    "0x70997970C51812dc3A010C7d01b50e0d17dc79C8",
    "0x3C44CdDdB6a900fa2b585dd299e03d12FA4293BC",
    "0x90F79bf6EB2c4f870365E785982E1f101E93b906",
  ];
  const GRACE_PERIOD_SECONDS = 7 * 24 * 60 * 60;        // 7 days
  const INACTIVITY_PERIOD_SECONDS = 180 * 24 * 60 * 60; // 180 days
  const INITIAL_DEPOSIT_ETH = "0";

  const [deployer] = await ethers.getSigners();
  console.log("Deploying with account:", deployer.address);
  console.log("Account balance:", (await ethers.provider.getBalance(deployer.address)).toString());

  const Vault = await ethers.getContractFactory("DigitalLegacyVault");
  const vault = await Vault.deploy(
    BENEFICIARY_ADDRESS,
    GUARDIANS,
    GRACE_PERIOD_SECONDS,
    INACTIVITY_PERIOD_SECONDS,
    { value: ethers.parseEther(INITIAL_DEPOSIT_ETH) }
  );

  await vault.waitForDeployment();

  console.log("DigitalLegacyVault deployed to:", await vault.getAddress());
  console.log("Beneficiary:", BENEFICIARY_ADDRESS);
  console.log("Guardians:", GUARDIANS);
  console.log("Grace period (s):", GRACE_PERIOD_SECONDS);
  console.log("Inactivity period (s):", INACTIVITY_PERIOD_SECONDS);
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});