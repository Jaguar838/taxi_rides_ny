const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");
const { time } = require("@nomicfoundation/hardhat-network-helpers");

describe("INRStaking System", function () {
  let inrs;
  let staking;
  let owner;
  let user;
  let feeCollector;

  const INITIAL_SUPPLY = ethers.parseUnits("100000", 18);
  const STAKE_AMOUNT = ethers.parseUnits("1000", 18);
  const REWARD_AMOUNT = ethers.parseUnits("7000", 18);

  beforeEach(async function () {
    [owner, user, feeCollector] = await ethers.getSigners();

    // 1. Деплоим токен через прокси
    const INRStablecoin = await ethers.getContractFactory("INRStablecoin");
    inrs = await upgrades.deployProxy(
      INRStablecoin,
      [owner.address, feeCollector.address],
      { initializer: "initialize", kind: "uups" }
    );
    await inrs.waitForDeployment();

    // 2. Деплоим стекинг
    const INRStaking = await ethers.getContractFactory("INRStaking");
    staking = await INRStaking.deploy(
      await inrs.getAddress(),
      await inrs.getAddress(),
      owner.address
    );
    await staking.waitForDeployment();

    // 3. Подготовка: минтим токены пользователю и для наград
    await inrs.mint(user.address, INITIAL_SUPPLY);
    await inrs.mint(owner.address, REWARD_AMOUNT);

    // Даем аппрув контракту стекинга от имени пользователя
    await inrs.connect(user).approve(await staking.getAddress(), INITIAL_SUPPLY);
  });

  describe("Stake & Rewards", function () {
    it("Должен корректно принимать токены в стекинг", async function () {
      await staking.connect(user).stake(STAKE_AMOUNT);
      
      const balance = await staking._balances(user.address);
      expect(balance).to.equal(STAKE_AMOUNT);
      expect(await staking.totalSupply()).to.equal(STAKE_AMOUNT);
    });

    it("Должен начислять награды со временем", async function () {
      // 1. Загружаем награды в контракт
      await inrs.transfer(await staking.getAddress(), REWARD_AMOUNT);
      await staking.notifyRewardAmount(REWARD_AMOUNT);

      // 2. Пользователь входит в стекинг
      await staking.connect(user).stake(STAKE_AMOUNT);

      // 3. Проматываем время на 1 день (86400 секунд)
      await time.increase(86400);

      const earned = await staking.earned(user.address);
      // За 1 день при рейтах на неделю должно капнуть примерно 1/7 от 7000 = 1000
      expect(earned).to.be.closeTo(ethers.parseUnits("1000", 18), ethers.parseUnits("1", 18));
    });

    it("Не должен позволять вывод в том же блоке (Flash Loan Protection)", async function () {
      await staking.connect(user).stake(STAKE_AMOUNT);
      
      // Попытка вывода сразу в том же блоке должна вызвать ошибку FlashLoanDetected
      await expect(
        staking.connect(user).withdraw(STAKE_AMOUNT)
      ).to.be.revertedWithCustomError(staking, "FlashLoanDetected");
    });
  });

  describe("Admin & Security", function () {
    it("Должен блокировать стекинг для пользователей в черном списке", async function () {
      await inrs.addToBlacklist(user.address);
      
      await expect(
        staking.connect(user).stake(STAKE_AMOUNT)
      ).to.be.revertedWithCustomError(staking, "BlacklistedUser");
    });

    it("Только владелец может вызывать notifyRewardAmount", async function () {
      await expect(
        staking.connect(user).notifyRewardAmount(REWARD_AMOUNT)
      ).to.be.revertedWith("Ownable: caller is not the owner");
    });
  });
});