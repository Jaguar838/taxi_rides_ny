const { ethers, upgrades } = require("hardhat");

async function main() {
  const [deployer] = await ethers.getSigners();

  console.log("--------------------------------------------------");
  console.log("Сеть:", network.name);
  console.log("Аккаунт деплоера:", deployer.address);
  console.log("Баланс деплоера:", (await ethers.provider.getBalance(deployer.address)).toString());
  console.log("--------------------------------------------------\n");

  // --- 1. Деплой токена INRStablecoin (через Прокси) ---
  console.log("1. Деплой INRStablecoin (Proxy)...");
  
  const INRStablecoin = await ethers.getContractFactory("INRStablecoin");
  
  // Аргументы для функции initialize: [initialOwner, feeCollector]
  // Мы временно ставим деплоера сборщиком налога
  const inrsProxy = await upgrades.deployProxy(
    INRStablecoin, 
    [deployer.address, deployer.address], 
    { initializer: "initialize", kind: "uups" }
  );

  await inrsProxy.waitForDeployment();
  const inrsAddress = await inrsProxy.getAddress();
  const inrsImplAddress = await upgrades.prepareUpgrade(inrsAddress, INRStablecoin);

  console.log("✅ INRStablecoin Proxy развернут по адресу:", inrsAddress);
  console.log("✅ Реализация (Implementation) развернута по адресу:", inrsImplAddress);

  // --- 2. Деплой контракта INRStaking ---
  console.log("\n2. Деплой INRStaking...");
  
  const INRStaking = await ethers.getContractFactory("INRStaking");
  
  // Аргументы конструктора: [_stakingToken, _rewardToken, initialOwner]
  // В данном случае награды выплачиваются в том же токене INRS
  const staking = await INRStaking.deploy(
    inrsAddress, 
    inrsAddress, 
    deployer.address
  );

  await staking.waitForDeployment();
  const stakingAddress = await staking.getAddress();

  console.log("✅ INRStaking развернут по адресу:", stakingAddress);

  // --- 3. Финальная настройка (Optional) ---
  console.log("\n3. Настройка связей...");
  
  // Устанавливаем контракт стекинга сборщиком налога, если нужно
  // await inrsProxy.setFeeCollector(stakingAddress);
  // console.log("✅ Сборщик налога изменен на адрес стекинга.");

  console.log("\n--------------------------------------------------");
  console.log("ДЕПЛОЙ ЗАВЕРШЕН УСПЕШНО");
  console.log("Сохраните эти адреса для верификации и фронтенда!");
  console.log("--------------------------------------------------");
}

main()
  .then(() => process.exit(0))
  .catch((error) => {
    console.error(error);
    process.exit(1);
  });