const { expect } = require("chai");
const { ethers } = require("hardhat");

/**
 * SelectiveTaxRouter Unit Tests
 * 
 * Tests core functionality using mock contracts:
 * - Deployment & ownership
 * - Tax configuration (single & batch)
 * - Tax exemptions
 * - View functions
 * - Pausability
 * - Emergency withdraw
 * 
 * Run: npx hardhat test test/SelectiveTaxRouter.local.test.js
 */

describe("SelectiveTaxRouter", function () {
  let router, factory, tokenA, tokenB, pool;
  let owner, user, vault;
  
  const FEE = 3000;
  const TAX_RATE = 1000; // 10%
  const INITIAL_BALANCE = ethers.parseEther("10000");
  const SWAP_AMOUNT = ethers.parseEther("100");

  beforeEach(async function () {
    [owner, user, vault] = await ethers.getSigners();

    // Deploy mock tokens
    const MockERC20 = await ethers.getContractFactory("contracts/mocks/MockERC20.sol:MockERC20");
    const tokenAContract = await MockERC20.deploy("Token A", "TKA");
    const tokenBContract = await MockERC20.deploy("Token B", "TKB");
    
    // Sort tokens (Uniswap convention: token0 < token1)
    if ((await tokenAContract.getAddress()) < (await tokenBContract.getAddress())) {
      tokenA = tokenAContract;
      tokenB = tokenBContract;
    } else {
      tokenA = tokenBContract;
      tokenB = tokenAContract;
    }

    // Deploy mock factory
    const MockFactory = await ethers.getContractFactory("MockUniswapV3Factory");
    factory = await MockFactory.deploy();

    // Create pool
    await factory.createPool(
      await tokenA.getAddress(),
      await tokenB.getAddress(),
      FEE
    );
    const poolAddress = await factory.getPool(
      await tokenA.getAddress(),
      await tokenB.getAddress(),
      FEE
    );
    pool = await ethers.getContractAt("MockUniswapV3Pool", poolAddress);

    // Deploy SelectiveTaxRouter
    const Router = await ethers.getContractFactory("SelectiveTaxRouter");
    router = await Router.deploy(await factory.getAddress());

    // Mint tokens
    await tokenA.mint(user.address, INITIAL_BALANCE);
    await tokenB.mint(user.address, INITIAL_BALANCE);
    await tokenA.mint(poolAddress, INITIAL_BALANCE); // Fund pool
    await tokenB.mint(poolAddress, INITIAL_BALANCE);

    // Approve router
    await tokenA.connect(user).approve(await router.getAddress(), ethers.MaxUint256);
    await tokenB.connect(user).approve(await router.getAddress(), ethers.MaxUint256);
  });

  describe("Deployment", function () {
    it("Should set factory correctly", async function () {
      expect(await router.factory()).to.equal(await factory.getAddress());
    });

    it("Should set owner correctly", async function () {
      expect(await router.owner()).to.equal(owner.address);
    });

    it("Should not be paused initially", async function () {
      expect(await router.paused()).to.be.false;
    });
  });

  describe("Tax Configuration", function () {
    it("Should allow owner to configure token tax", async function () {
      await router.setTokenTaxConfig(
        await tokenA.getAddress(),
        true,
        vault.address,
        TAX_RATE
      );

      const [isTaxable, vaultAddr, taxRate] = await router.getTokenTaxConfig(
        await tokenA.getAddress()
      );
      expect(isTaxable).to.be.true;
      expect(vaultAddr).to.equal(vault.address);
      expect(taxRate).to.equal(TAX_RATE);
    });

    it("Should emit TokenTaxConfigured event", async function () {
      await expect(
        router.setTokenTaxConfig(await tokenA.getAddress(), true, vault.address, TAX_RATE)
      )
        .to.emit(router, "TokenTaxConfigured")
        .withArgs(await tokenA.getAddress(), true, vault.address, TAX_RATE);
    });

    it("Should reject zero vault for taxable token", async function () {
      await expect(
        router.setTokenTaxConfig(await tokenA.getAddress(), true, ethers.ZeroAddress, TAX_RATE)
      ).to.be.revertedWith("Vault cannot be zero for taxable token");
    });

    it("Should reject tax rate above max", async function () {
      await expect(
        router.setTokenTaxConfig(await tokenA.getAddress(), true, vault.address, 3000) // 30% > 25% max
      ).to.be.revertedWith("Tax rate must be 0 < rate <= MAX");
    });

    it("Should reject non-owner calling setTokenTaxConfig", async function () {
      await expect(
        router.connect(user).setTokenTaxConfig(await tokenA.getAddress(), true, vault.address, TAX_RATE)
      ).to.be.reverted;
    });

    it("Should allow disabling tax", async function () {
      await router.setTokenTaxConfig(await tokenA.getAddress(), true, vault.address, TAX_RATE);
      await router.setTokenTaxConfig(await tokenA.getAddress(), false, ethers.ZeroAddress, 0);

      const [isTaxable] = await router.getTokenTaxConfig(await tokenA.getAddress());
      expect(isTaxable).to.be.false;
    });

    it("Should configure batch tokens", async function () {
      const tokens = [await tokenA.getAddress(), await tokenB.getAddress()];
      await router.setTokenTaxConfigBatch(tokens, true, vault.address, TAX_RATE);

      const [taxableA] = await router.getTokenTaxConfig(tokens[0]);
      const [taxableB] = await router.getTokenTaxConfig(tokens[1]);
      expect(taxableA).to.be.true;
      expect(taxableB).to.be.true;
    });

    it("Should auto-exempt vault from tax", async function () {
      await router.setTokenTaxConfig(await tokenA.getAddress(), true, vault.address, TAX_RATE);
      expect(await router.isTaxExempt(vault.address)).to.be.true;
    });
  });

  describe("Tax Exemption", function () {
    it("Should allow owner to set tax exemption", async function () {
      await router.setTaxExempt(user.address, true);
      expect(await router.isTaxExempt(user.address)).to.be.true;
    });

    it("Should emit TaxExemptionUpdated event", async function () {
      await expect(router.setTaxExempt(user.address, true))
        .to.emit(router, "TaxExemptionUpdated")
        .withArgs(user.address, true);
    });

    it("Should reject non-owner setting exemption", async function () {
      await expect(
        router.connect(user).setTaxExempt(user.address, true)
      ).to.be.reverted;
    });
  });

  describe("View Functions", function () {
    beforeEach(async function () {
      await router.setTokenTaxConfig(await tokenA.getAddress(), true, vault.address, TAX_RATE);
    });

    it("Should correctly report willBeTaxed", async function () {
      expect(await router.willBeTaxed(await tokenA.getAddress(), user.address)).to.be.true;
      expect(await router.willBeTaxed(await tokenB.getAddress(), user.address)).to.be.false;
    });

    it("Should correctly calculate tax", async function () {
      const [taxAmount, swapAmount, vaultAddr] = await router.calculateTax(
        await tokenA.getAddress(),
        user.address,
        SWAP_AMOUNT
      );
      
      const expectedTax = SWAP_AMOUNT * BigInt(TAX_RATE) / 10000n;
      expect(taxAmount).to.equal(expectedTax);
      expect(swapAmount).to.equal(SWAP_AMOUNT - expectedTax);
      expect(vaultAddr).to.equal(vault.address);
    });

    it("Should return zero tax for exempt user", async function () {
      await router.setTaxExempt(user.address, true);
      
      const [taxAmount, swapAmount] = await router.calculateTax(
        await tokenA.getAddress(),
        user.address,
        SWAP_AMOUNT
      );
      
      expect(taxAmount).to.equal(0);
      expect(swapAmount).to.equal(SWAP_AMOUNT);
    });
  });

  describe("Pausability", function () {
    it("Should allow owner to pause", async function () {
      await router.pause();
      expect(await router.paused()).to.be.true;
    });

    it("Should allow owner to unpause", async function () {
      await router.pause();
      await router.unpause();
      expect(await router.paused()).to.be.false;
    });

    it("Should reject non-owner pause", async function () {
      await expect(router.connect(user).pause()).to.be.reverted;
    });
  });

  describe("Emergency Withdraw", function () {
    it("Should allow emergency withdraw when paused", async function () {
      // Send some tokens to router
      await tokenA.mint(await router.getAddress(), SWAP_AMOUNT);
      
      await router.pause();
      await router.emergencyWithdraw(
        await tokenA.getAddress(),
        owner.address,
        SWAP_AMOUNT
      );
      
      expect(await tokenA.balanceOf(owner.address)).to.equal(SWAP_AMOUNT);
    });

    it("Should reject emergency withdraw when not paused", async function () {
      await tokenA.mint(await router.getAddress(), SWAP_AMOUNT);
      
      await expect(
        router.emergencyWithdraw(await tokenA.getAddress(), owner.address, SWAP_AMOUNT)
      ).to.be.reverted;
    });

    it("Should reject emergency withdraw from non-owner", async function () {
      await tokenA.mint(await router.getAddress(), SWAP_AMOUNT);
      await router.pause();
      
      await expect(
        router.connect(user).emergencyWithdraw(await tokenA.getAddress(), user.address, SWAP_AMOUNT)
      ).to.be.reverted;
    });
  });
});
