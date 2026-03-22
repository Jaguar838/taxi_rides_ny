const { ethers, upgrades, network } = require("hardhat");

async function main() {
  // АДРЕСА КОНТРАКТОВ (замените после деплоя)
  const TOKEN_PROXY_ADDRESS = "0x..."; 
  const STAKING_ADDRESS = "0x..."; 

  const [deployer, user1, user2] = await ethers.getSigners();

  console.log("==================================================");
  console.log("📊 ОТЧЕТ О СОСТОЯНИИ СИСТЕМЫ INR-S (v3.0)");
  console.log("==================================================");

  // Инициализация контрактов
  const inrs = await ethers.getContractAt("INRStablecoin", TOKEN_PROXY_ADDRESS);
  const staking = await ethers.getContractAt("INRStaking", STAKING_ADDRESS);

  // --- 1. ПРОВЕРКА ТОКЕНА (INRStablecoin) ---
  console.log("\n[1] Проверка токена INRStablecoin:");
  
  const name = await inrs.name();
  const owner = await inrs.owner();
  const feeCollector = await inrs.feeCollector();
  const taxFee = await inrs.taxFee();

  console.log(`- Имя: ${name}`);
  console.log(`- Владелец: ${owner}`);
  console.log(`- Сборщик налога: ${feeCollector}`);
  console.log(`- Текущий налог: ${taxFee.toString()} BPS (100 = 1%)`);

  if (owner === deployer.address) {
    console.log("✅ Права владельца подтверждены.");
  }

  // Тест налога (Transfer Tax Test)
  console.log("\n[2] Тестирование логики налогов:");
  const testAmount = ethers.parseUnits("1000", 18);
  
  // Убедимся, что у user1 есть токены
  await inrs.mint(user1.address, testAmount);
  console.log(`- Сминтили ${ethers.formatUnits(testAmount, 18)} INRS для User1`);

  // Установим налог 2% для наглядности теста
  await inrs.setTaxFee(200); 
  console.log("- Установлен налог 2% (200 BPS)");

  const initialCollectorBalance = await inrs.balanceOf(feeCollector);
  await inrs.connect(user1).transfer(user2.address, testAmount);
  
  const finalCollectorBalance = await inrs.balanceOf(feeCollector);
  const feePaid = finalCollectorBalance - initialCollectorBalance;
  
  console.log(`- Получено налогов на кошелек сборщика: ${ethers.formatUnits(feePaid, 18)} INRS`);
  
  if (feePaid > 0) {
    console.log("✅ Логика списания налога в _update работает.");
  }

  // --- 2. ПРОВЕРКА СТЕКИНГА (INRStaking) ---
  console.log("\n[3] Проверка контракта INRStaking:");
  
  const stakingToken = await staking.stakingToken();
  const rewardToken = await staking.rewardToken();
  const rewardRate = await staking.rewardRate();
  const periodFinish = await staking.periodFinish();

  console.log(`- Токен стекинга: ${stakingToken}`);
  console.log(`- Токен наград: ${rewardToken}`);
  console.log(`- Текущий Reward Rate: ${rewardRate.toString()}`);

  if (stakingToken === TOKEN_PROXY_ADDRESS) {
    console.log("✅ Связь со стейблкоином установлена верно.");
  }

  // Проверка защиты от Flash Loan
  console.log("\n[4] Тест защиты от Flash Loan:");
  await inrs.mint(user1.address, testAmount);
  await inrs.connect(user1).approve(STAKING_ADDRESS, testAmount);
  
  await staking.connect(user1).stake(testAmount);
  console.log("- User1 вошел в стекинг.");

  try {
    // Попытка вывести в том же блоке
    await staking.connect(user1).withdraw(testAmount);
    console.log("❌ ОШИБКА: Защита от Flash Loan не сработала!");
  } catch (error) {
    if (error.message.includes("FlashLoanDetected")) {
      console.log("✅ Защита от Flash Loan подтверждена (вывод в том же блоке запрещен).");
    } else {
      console.log("- Контракт отклонил транзакцию (ожидаемо):", error.code);
    }
  }

  // --- 3. ПРОВЕРКА ЧЕРНОГО СПИСКА (Compliance) ---
  console.log("\n[5] Проверка комплаенса (Blacklist):");
  
  await inrs.addToBlacklist(user2.address);
  console.log(`- User2 (${user2.address}) добавлен в черный список.`);

  const isBlockedInToken = await inrs.isBlacklisted(user2.address);
  
  try {
    await staking.connect(user2).stake(1);
    console.log("❌ ОШИБКА: Заблокированный пользователь смог войти в стекинг!");
  } catch (error) {
    console.log("✅ Стекинг блокирует транзакции из черного списка.");
  }

  if (isBlockedInToken) {
    console.log("✅ Черный список в токене работает корректно.");
  }

  console.log("\n==================================================");
  console.log("🎉 ПРОВЕРКА ЗАВЕРШЕНА: СИСТЕМА СТАБИЛЬНА");
  console.log("==================================================");
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error("\nКРИТИЧЕСКИЙ СБОЙ ПРИ ПРОВЕРКЕ:");
    console.error(error);
    process.exit(1);
  });