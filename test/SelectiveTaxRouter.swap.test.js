const { expect } = require("chai");
const { ethers } = require("hardhat");

/**
 * SelectiveTaxRouter Swap Validation Tests
 * 
 * Tests swap input validation:
 * - Pause enforcement
 * - Deadline validation
 * - Recipient validation
 * - Token validation
 * 
 * Run: npx hardhat test test/SelectiveTaxRouter.swap.test.js
 */

describe("SelectiveTaxRouter Swaps", function () {
  let router, factory;
  let owner, user, vault;
  let tokenA, tokenB;
  
  const FEE = 3000;
  const TAX_RATE = 1000; // 10%
  const SWAP_AMOUNT = ethers.parseEther("1");

  beforeEach(async function () {
    [owner, user, vault] = await ethers.getSigners();

    // Deploy mock factory
    const MockFactory = await ethers.getContractFactory("MockUniswapV3Factory");
    factory = await MockFactory.deploy();

    // Deploy fresh tokens for testing
    const MockERC20 = await ethers.getContractFactory("contracts/mocks/MockERC20.sol:MockERC20");
    const tokenADeploy = await MockERC20.deploy("Token A", "TKA");
    const tokenBDeploy = await MockERC20.deploy("Token B", "TKB");
    
    // Sort tokens
    if ((await tokenADeploy.getAddress()) < (await tokenBDeploy.getAddress())) {
      tokenA = tokenADeploy;
      tokenB = tokenBDeploy;
    } else {
      tokenA = tokenBDeploy;
      tokenB = tokenADeploy;
    }

    // Deploy router with mock factory
    const Router = await ethers.getContractFactory("SelectiveTaxRouter");
    router = await Router.deploy(await factory.getAddress());

    // Mint tokens to user
    await tokenA.mint(user.address, ethers.parseEther("10000"));
    await tokenB.mint(user.address, ethers.parseEther("10000"));

    // Approve router
    await tokenA.connect(user).approve(await router.getAddress(), ethers.MaxUint256);
    await tokenB.connect(user).approve(await router.getAddress(), ethers.MaxUint256);
  });

  describe("exactInputSingle", function () {
    it("Should reject swap when paused", async function () {
      await router.pause();

      await expect(
        router.connect(user).exactInputSingle({
          tokenIn: await tokenA.getAddress(),
          tokenOut: await tokenB.getAddress(),
          fee: FEE,
          recipient: user.address,
          deadline: Math.floor(Date.now() / 1000) + 3600,
          amountIn: SWAP_AMOUNT,
          amountOutMinimum: 0,
          sqrtPriceLimitX96: 0
        })
      ).to.be.reverted;
    });

    it("Should reject expired deadline", async function () {
      await expect(
        router.connect(user).exactInputSingle({
          tokenIn: await tokenA.getAddress(),
          tokenOut: await tokenB.getAddress(),
          fee: FEE,
          recipient: user.address,
          deadline: Math.floor(Date.now() / 1000) - 3600, // Past deadline
          amountIn: SWAP_AMOUNT,
          amountOutMinimum: 0,
          sqrtPriceLimitX96: 0
        })
      ).to.be.revertedWith("Transaction too old");
    });

    it("Should reject zero recipient", async function () {
      await expect(
        router.connect(user).exactInputSingle({
          tokenIn: await tokenA.getAddress(),
          tokenOut: await tokenB.getAddress(),
          fee: FEE,
          recipient: ethers.ZeroAddress,
          deadline: Math.floor(Date.now() / 1000) + 3600,
          amountIn: SWAP_AMOUNT,
          amountOutMinimum: 0,
          sqrtPriceLimitX96: 0
        })
      ).to.be.revertedWith("Invalid params");
    });

    it("Should reject same token swap", async function () {
      await expect(
        router.connect(user).exactInputSingle({
          tokenIn: await tokenA.getAddress(),
          tokenOut: await tokenA.getAddress(),
          fee: FEE,
          recipient: user.address,
          deadline: Math.floor(Date.now() / 1000) + 3600,
          amountIn: SWAP_AMOUNT,
          amountOutMinimum: 0,
          sqrtPriceLimitX96: 0
        })
      ).to.be.revertedWith("Tokens must differ");
    });
  });

  describe("exactOutputSingle", function () {
    it("Should reject swap when paused", async function () {
      await router.pause();

      await expect(
        router.connect(user).exactOutputSingle({
          tokenIn: await tokenA.getAddress(),
          tokenOut: await tokenB.getAddress(),
          fee: FEE,
          recipient: user.address,
          deadline: Math.floor(Date.now() / 1000) + 3600,
          amountOut: SWAP_AMOUNT,
          amountInMaximum: ethers.parseEther("10"),
          sqrtPriceLimitX96: 0
        })
      ).to.be.reverted;
    });

    it("Should reject expired deadline", async function () {
      await expect(
        router.connect(user).exactOutputSingle({
          tokenIn: await tokenA.getAddress(),
          tokenOut: await tokenB.getAddress(),
          fee: FEE,
          recipient: user.address,
          deadline: Math.floor(Date.now() / 1000) - 3600,
          amountOut: SWAP_AMOUNT,
          amountInMaximum: ethers.parseEther("10"),
          sqrtPriceLimitX96: 0
        })
      ).to.be.revertedWith("Transaction too old");
    });
  });
});
