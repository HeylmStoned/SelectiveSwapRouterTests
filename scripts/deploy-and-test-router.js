/**
 * SelectiveTaxRouter - Testnet Deployment & Verification Script
 * 
 * Deploys the router and verifies tax collection works on-chain.
 * 
 * Run: npx hardhat run scripts/deploy-and-test-router.js --network megaethTestnet
 */

const { ethers } = require("hardhat");

// MegaETH testnet Uniswap V3 deployment
const UNISWAP = {
  factory: "0x94996d371622304f2eb85df1eb7f328f7b317c3e",
  quoter: "0xcee153bd81db8a2d6f93fcceb4a9af26fc36ce49",
};

// Your tokens
const TOKENS = {
  WETH: "0x4200000000000000000000000000000000000006",
  TAX_TOKEN: "0x2e0b818640aa7054cbc32afca8ee46b2b4164490",
};

const FEE = 3000; // 0.3%
const TAX_RATE = 1000; // 10%

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deployer:", deployer.address);
  console.log("Balance:", ethers.formatEther(await ethers.provider.getBalance(deployer.address)), "ETH\n");

  // ==================== DEPLOY ROUTER ====================
  console.log("=== Deploying SelectiveTaxRouter ===");
  
  const Router = await ethers.getContractFactory("SelectiveTaxRouter");
  const router = await Router.deploy(UNISWAP.factory);
  await router.waitForDeployment();
  
  const routerAddress = await router.getAddress();
  console.log("✅ Router deployed:", routerAddress);

  // ==================== CONFIGURE TAX ====================
  console.log("\n=== Configuring Tax ===");
  
  // Use a separate vault address (not deployer, since vaults are auto-exempted!)
  // This is a random address for testing - in production use a real vault/multisig
  const vault = "0x000000000000000000000000000000000000dEaD"; // burn address as test vault
  
  // Configure TAX_TOKEN as taxable
  const txConfig = await router.setTokenTaxConfig(
    TOKENS.TAX_TOKEN,
    true,
    vault,
    TAX_RATE
  );
  await txConfig.wait();
  console.log("✅ TAX_TOKEN configured as taxable (10% tax)");
  
  // Verify config
  const [isTaxable, vaultAddr, rate] = await router.getTokenTaxConfig(TOKENS.TAX_TOKEN);
  console.log(`   - isTaxable: ${isTaxable}`);
  console.log(`   - vault: ${vaultAddr}`);
  console.log(`   - taxRate: ${rate} (${Number(rate) / 100}%)`);

  // ==================== TEST SWAP ====================
  console.log("\n=== Testing Swap ===");
  
  // Get token contracts
  const taxToken = await ethers.getContractAt("IERC20", TOKENS.TAX_TOKEN);
  const weth = await ethers.getContractAt("IERC20", TOKENS.WETH);
  
  // Check balances
  const balanceTaxToken = await taxToken.balanceOf(deployer.address);
  const balanceWeth = await weth.balanceOf(deployer.address);
  console.log("TAX_TOKEN balance:", ethers.formatEther(balanceTaxToken));
  console.log("WETH balance:", ethers.formatEther(balanceWeth));
  
  if (balanceTaxToken < ethers.parseEther("1")) {
    console.log("⚠️  Need at least 1 TAX_TOKEN to test swap");
    console.log("\n=== Deployment Complete ===");
    console.log("Router:", routerAddress);
    return;
  }

  // Approve router
  console.log("\nApproving router...");
  const approveTx = await taxToken.approve(routerAddress, ethers.MaxUint256);
  await approveTx.wait();
  console.log("✅ Approved");

  // Calculate expected tax
  const swapAmount = ethers.parseEther("1");
  const [taxAmount, swapAmountAfterTax] = await router.calculateTax(
    TOKENS.TAX_TOKEN,
    deployer.address,
    swapAmount
  );
  console.log(`\nSwapping ${ethers.formatEther(swapAmount)} TAX_TOKEN -> WETH`);
  console.log(`Expected tax: ${ethers.formatEther(taxAmount)} TAX_TOKEN (10%)`);
  console.log(`Amount to swap: ${ethers.formatEther(swapAmountAfterTax)} TAX_TOKEN`);

  // Record balances before
  const vaultBalanceBefore = await taxToken.balanceOf(vault);
  const userTaxTokenBefore = await taxToken.balanceOf(deployer.address);
  const userWethBefore = await weth.balanceOf(deployer.address);

  // Execute swap
  console.log("\nExecuting exactInputSingle...");
  try {
    const deadline = Math.floor(Date.now() / 1000) + 3600;
    
    const swapTx = await router.exactInputSingle({
      tokenIn: TOKENS.TAX_TOKEN,
      tokenOut: TOKENS.WETH,
      fee: FEE,
      recipient: deployer.address,
      deadline: deadline,
      amountIn: swapAmount,
      amountOutMinimum: 0, // Accept any amount for testing
      sqrtPriceLimitX96: 0
    });
    
    const receipt = await swapTx.wait();
    console.log("✅ Swap successful! Gas used:", receipt.gasUsed.toString());

    // Check balances after
    const vaultBalanceAfter = await taxToken.balanceOf(vault);
    const userTaxTokenAfter = await taxToken.balanceOf(deployer.address);
    const userWethAfter = await weth.balanceOf(deployer.address);

    console.log("\n=== Results ===");
    console.log("Tax collected:", ethers.formatEther(vaultBalanceAfter - vaultBalanceBefore), "TAX_TOKEN");
    console.log("TAX_TOKEN spent:", ethers.formatEther(userTaxTokenBefore - userTaxTokenAfter));
    console.log("WETH received:", ethers.formatEther(userWethAfter - userWethBefore));

    // Verify tax was collected correctly
    if (vaultBalanceAfter - vaultBalanceBefore === taxAmount) {
      console.log("\n✅ TAX COLLECTION VERIFIED!");
    } else {
      console.log("\n⚠️  Tax amount mismatch");
    }

  } catch (error) {
    console.log("❌ Swap failed:", error.message);
    
    // Common issues
    if (error.message.includes("Pool does not exist") || error.message.includes("invalid opcode")) {
      console.log("\n💡 Tip: Make sure a pool exists for TAX_TOKEN/WETH with fee", FEE);
      console.log("   You may need to create a pool or use a different fee tier (500, 3000, 10000)");
    }
  }

  // ==================== SUMMARY ====================
  console.log("\n=== Deployment Summary ===");
  console.log("Router:", routerAddress);
  console.log("Factory:", UNISWAP.factory);
  console.log("Taxable Token:", TOKENS.TAX_TOKEN);
  console.log("Vault:", vault);
  console.log("Tax Rate:", TAX_RATE / 100, "%");
}

main().catch(console.error);
