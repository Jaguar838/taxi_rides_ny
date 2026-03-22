// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

import "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20BurnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/Ownable2StepUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/ReentrancyGuardUpgradeable.sol"; // Добавлено
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

/**
 * @title INRStablecoin
 * @author Gemini & AI Collaboration
 * @notice Основной контракт стейблкоина INR-S с поддержкой налогов, черного списка и апгрейдов.
 * @dev Реализует стандарт ERC20 с использованием UUPS прокси и защиты от реентранси.
 */
contract INRStablecoin is 
    Initializable, 
    ERC20Upgradeable, 
    ERC20BurnableUpgradeable, 
    ERC20PermitUpgradeable, 
    PausableUpgradeable, 
    Ownable2StepUpgradeable, 
    ReentrancyGuardUpgradeable, // Добавлено
    UUPSUpgradeable 
{
    // --- Ошибки ---
    error BlacklistedUser();
    error FeeTooHigh();
    error FeeExceedsAmount();
    error MintLimitExceeded();

    // --- Состояние ---
    mapping(address => bool) private _blacklist;

    /// @notice Процент комиссии (100 = 1%).
    uint256 public taxFee;
    
    /// @notice Адрес для сбора комиссий.
    address public feeCollector;
    
    /// @dev Базисные пункты (100.00%).
    uint256 private constant MAX_BPS = 10000;

    // --- События ---
    event AddedToBlacklist(address indexed account);
    event RemovedFromBlacklist(address indexed account);
    event TaxFeeUpdated(uint256 oldFee, uint256 newFee);
    event FeeCollectorUpdated(address indexed oldCollector, address indexed newCollector);

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    /**
     * @notice Инициализация контракта (заменяет конструктор).
     * @param initialOwner Адрес владельца.
     * @param _feeCollector Адрес сборщика налога.
     */
    function initialize(address initialOwner, address _feeCollector) public initializer {
        __ERC20_init("Indian Rupee Stablecoin", "INRS");
        __ERC20Burnable_init();
        __ERC20Permit_init("Indian Rupee Stablecoin");
        __Pausable_init();
        __Ownable2Step_init();
        __ReentrancyGuard_init(); // Добавлено

        feeCollector = _feeCollector;
        taxFee = 0;
        
        emit TaxFeeUpdated(0, 0); // Событие при инициализации
        emit FeeCollectorUpdated(address(0), _feeCollector);
        
        _transferOwnership(initialOwner);
    }

    // --- Функции управления ---

    /**
     * @notice Создание новых токенов.
     * @param to Получатель.
     * @param amount Количество.
     */
    function mint(address to, uint256 amount) external onlyOwner whenNotPaused {
        if (totalSupply() + amount < totalSupply()) revert MintLimitExceeded(); // Защита от overflow
        if (_blacklist[to]) revert BlacklistedUser();
        _mint(to, amount);
    }

    /** @notice Приостановка всех переводов. */
    function pause() external onlyOwner { _pause(); }

    /** @notice Возобновление переводов. */
    function unpause() external onlyOwner { _unpause(); }

    /** @notice Добавление адреса в черный список. */
    function addToBlacklist(address account) external onlyOwner {
        _blacklist[account] = true;
        emit AddedToBlacklist(account);
    }

    /** @notice Удаление адреса из черного списка. */
    function removeFromBlacklist(address account) external onlyOwner {
        _blacklist[account] = false;
        emit RemovedFromBlacklist(account);
    }

    /** @notice Установка размера налога (макс 5%). */
    function setTaxFee(uint256 _newFee) external onlyOwner {
        if (_newFee > 500) revert FeeTooHigh(); // Лимит 5%
        emit TaxFeeUpdated(taxFee, _newFee);
        taxFee = _newFee;
    }

    /** @notice Установка адреса сборщика налога. */
    function setFeeCollector(address _newCollector) external onlyOwner {
        if (_newCollector == address(0)) revert("Zero address");
        if (_blacklist[_newCollector]) revert BlacklistedUser(); // Замечание аудитора
        emit FeeCollectorUpdated(feeCollector, _newCollector);
        feeCollector = _newCollector;
    }

    // --- Внутренняя логика ---

    /**
     * @dev Внутренняя функция перевода. Внедрена защита от реентранси.
     */
    function _update(address from, address to, uint256 value)
        internal
        override
        whenNotPaused
        nonReentrant // Защита от реентранси (критическое замечание)
    {
        if (_blacklist[from] || _blacklist[to]) revert BlacklistedUser();

        if (from != address(0) && to != address(0) && from != owner() && from != feeCollector) {
            uint256 feeAmount = (value * taxFee) / MAX_BPS;
            if (feeAmount > value) revert FeeExceedsAmount(); // Защита от DoS

            if (feeAmount > 0) {
                uint256 amountAfterFee = value - feeAmount;
                super._update(from, feeCollector, feeAmount);
                super._update(from, to, amountAfterFee);
            } else {
                super._update(from, to, value);
            }
        } else {
            super._update(from, to, value);
        }
    }

    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    /** @notice Проверка статуса черного списка. */
    function isBlacklisted(address account) public view returns (bool) {
        return _blacklist[account];
    }

    // Резерв памяти (уменьшен из-за добавления ReentrancyGuard)
    uint256[45] private __gap;
}