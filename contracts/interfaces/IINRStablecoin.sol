// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title IINRStablecoin
 * @notice Интерфейс для взаимодействия с контрактом INRStablecoin.
 * @dev Наследует IERC20, добавляя специфичные для проекта функции (Blacklist).
 */
interface IINRStablecoin is IERC20 {
    /**
     * @notice Возвращает статус блокировки адреса.
     * @param account Адрес для проверки.
     * @return true, если адрес находится в черном списке.
     */
    function isBlacklisted(address account) external view returns (bool);

    /**
     * @notice Возвращает текущий размер комиссии в базисных пунктах.
     */
    function taxFee() external view returns (uint256);

    /**
     * @notice Возвращает адрес текущего сборщика комиссий.
     */
    function feeCollector() external view returns (address);
}