const { ethers, upgrades } = require("hardhat");

async function main() {
  // АДРЕС ВАШЕГО ПРОКСИ (полученный после выполнения deploy.js)
  const PROXY_ADDRESS = "0x..."; 

  const [deployer] = await ethers.getSigners();

  console.log("--------------------------------------------------");
  console.log("Начинаю процесс обновления контракта...");
  console.log("Сеть:", network.name);
  console.log("Аккаунт администратора:", deployer.address);
  console.log("Адрес прокси:", PROXY_ADDRESS);
  console.log("--------------------------------------------------\n");

  // 1. Получаем фабрику для новой версии контракта
  // Даже если вы просто исправили баг в текущем коде, Hardhat поймет, что это новая реализация
  const INRStablecoinV2 = await ethers.getContractFactory("INRStablecoin");

  console.log("Подготовка обновления...");

  // 2. Выполняем проверку совместимости и деплой новой реализации
  // Функция upgradeProxy сама проверит, не нарушает ли новый код структуру памяти (storage layout)
  const upgraded = await upgrades.upgradeProxy(PROXY_ADDRESS, INRStablecoinV2, {
    kind: "uups"
  });

  await upgraded.waitForDeployment();

  // 3. Получаем адрес новой реализации
  const newImplementationAddress = await upgrades.prepareUpgrade(PROXY_ADDRESS, INRStablecoinV2);
  
  console.log("✅ Контракт успешно обновлен!");
  console.log("✅ Адрес прокси остался прежним:", await upgraded.getAddress());
  console.log("✅ Новый адрес реализации (Implementation):", newImplementationAddress);

  console.log("\n--------------------------------------------------");
  console.log("СОВЕТ: Теперь рекомендуется верифицировать новую реализацию:");
  console.log(`npx hardhat verify --network ${network.name} ${newImplementationAddress}`);
  console.log("--------------------------------------------------");
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error("\n❌ Ошибка при обновлении:");
    console.error(error);
    process.exit(1);
  });