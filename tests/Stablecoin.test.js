const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");

describe("INRStablecoin (v3.0) - Модульные тесты", function () {
  let inrs;
  let owner;
  let feeCollector;
  let user1;
  let user2;
  let blacklistedUser;

  const NAME = "Indian Rupee Stablecoin";
  const SYMBOL = "INRS";
  const DECIMALS = 18;
  const INITIAL_MINT = ethers.parseUnits("10000", DECIMALS);
  const TAX_BPS = 100; // 1%

  beforeEach(async function () {
    [owner, feeCollector, user1, user2, blacklistedUser] = await ethers.getSigners();

    // Развертывание прокси-контракта
    const INRStablecoin = await ethers.getContractFactory("INRStablecoin");
    inrs = await upgrades.deployProxy(
      INRStablecoin,
      [owner.address, feeCollector.address],
      { initializer: "initialize", kind: "uups" }
    );
    await inrs.waitForDeployment();
  });

  describe("Инициализация и метаданные", function () {
    it("Должен иметь корректное имя и символ", async function () {
      expect(await inrs.name()).to.equal(NAME);
      expect(await inrs.symbol()).to.equal(SYMBOL);
    });

    it("Должен устанавливать правильного владельца и сборщика налога", async function () {
      expect(await inrs.owner()).to.equal(owner.address);
      expect(await inrs.feeCollector()).to.equal(feeCollector.address);
    });
  });

  describe("Функция Mint (Эмиссия)", function () {
    it("Владелец может минтить токены", async function () {
      await inrs.mint(user1.address, INITIAL_MINT);
      expect(await inrs.balanceOf(user1.address)).to.equal(INITIAL_MINT);
    });

    it("Не-владелец не может минтить токены", async function () {
      await expect(
        inrs.connect(user1).mint(user1.address, INITIAL_MINT)
      ).to.be.revertedWithCustomError(inrs, "OwnableUnauthorizedAccount");
    });

    it("Должен предотвращать минт на адрес в черном списке", async function () {
      await inrs.addToBlacklist(blacklistedUser.address);
      await expect(
        inrs.mint(blacklistedUser.address, INITIAL_MINT)
      ).to.be.revertedWithCustomError(inrs, "BlacklistedUser");
    });
  });

  describe("Логика налога (Tax Fee)", function () {
    it("Должен корректно взимать налог при переводе", async function () {
      // Устанавливаем налог 1%
      await inrs.setTaxFee(TAX_BPS);
      await inrs.mint(user1.address, INITIAL_MINT);

      const transferAmount = ethers.parseUnits("1000", DECIMALS); // 1000 INRS
      const expectedFee = ethers.parseUnits("10", DECIMALS);      // 10 INRS (1%)
      const expectedAmount = transferAmount - expectedFee;      // 990 INRS

      await inrs.connect(user1).transfer(user2.address, transferAmount);

      expect(await inrs.balanceOf(user2.address)).to.equal(expectedAmount);
      expect(await inrs.balanceOf(feeCollector.address)).to.equal(expectedFee);
    });

    it("Не должен взимать налог с владельца или сборщика налога", async function () {
      await inrs.setTaxFee(TAX_BPS);
      await inrs.mint(owner.address, INITIAL_MINT);

      await inrs.transfer(user1.address, INITIAL_MINT);
      
      // Владелец (from == owner) не платит налог
      expect(await inrs.balanceOf(user1.address)).to.equal(INITIAL_MINT);
      expect(await inrs.balanceOf(feeCollector.address)).to.equal(0);
    });

    it("Должен ограничивать максимальный налог до 5%", async function () {
      await expect(inrs.setTaxFee(501)).to.be.revertedWithCustomError(inrs, "FeeTooHigh");
    });
  });

  describe("Черный список (Blacklist)", function () {
    beforeEach(async function () {
      await inrs.mint(user1.address, INITIAL_MINT);
      await inrs.addToBlacklist(user1.address);
    });

    it("Заблокированный пользователь не может отправлять токены", async function () {
      await expect(
        inrs.connect(user1).transfer(user2.address, INITIAL_MINT)
      ).to.be.revertedWithCustomError(inrs, "BlacklistedUser");
    });

    it("Токены не могут быть отправлены заблокированному пользователю", async function () {
      await inrs.mint(owner.address, INITIAL_MINT);
      await expect(
        inrs.transfer(user1.address, INITIAL_MINT)
      ).to.be.revertedWithCustomError(inrs, "BlacklistedUser");
    });

    it("Сборщик налога не может быть в черном списке", async function () {
      await expect(
        inrs.setFeeCollector(user1.address)
      ).to.be.revertedWithCustomError(inrs, "BlacklistedUser");
    });
  });

  describe("Пауза (Pausable)", function () {
    it("Переводы должны быть запрещены во время паузы", async function () {
      await inrs.mint(user1.address, INITIAL_MINT);
      await inrs.pause();
      
      await expect(
        inrs.connect(user1).transfer(user2.address, INITIAL_MINT)
      ).to.be.revertedWithCustomError(inrs, "EnforcedPause");
    });

    it("Только владелец может управлять паузой", async function () {
      await expect(
        inrs.connect(user1).pause()
      ).to.be.revertedWithCustomError(inrs, "OwnableUnauthorizedAccount");
    });
  });

  describe("Управление владельцем (Ownable2Step)", function () {
    it("Должен требовать подтверждения от нового владельца", async function () {
      await inrs.transferOwnership(user1.address);
      
      // Статус владения еще не изменился
      expect(await inrs.owner()).to.equal(owner.address);
      expect(await inrs.pendingOwner()).to.equal(user1.address);

      // Подтверждение
      await inrs.connect(user1).acceptOwnership();
      expect(await inrs.owner()).to.equal(user1.address);
    });
  });
});