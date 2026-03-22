// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

// Импортируем ТОЛЬКО апгрейдируемые версии для корректной работы через Прокси
import "@openzeppelin/contracts-upgradeable/token/ERC20/ERC20Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20BurnableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC20/extensions/ERC20PermitUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/Ownable2StepUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";

/**
 * @title INRStablecoin
 * @dev Профессиональный стейблкоин: UUPS, Permit, Tax Fee, Blacklist, Ownable2Step.
 */
contract INRStablecoin is 
    Initializable, 
    ERC20Upgradeable, 
    ERC20BurnableUpgradeable, 
    ERC20PermitUpgradeable, 
    PausableUpgradeable, 
    Ownable2StepUpgradeable, 
    UUPSUpgradeable 
{
    // Состояние (Storage)
    mapping(address => bool) private _blacklist;
    uint256 public taxFee; // 100 = 1%
    address public feeCollector;
    uint256 private constant MAX_BPS = 10000;

    // События (Events)
    event AddedToBlacklist(address indexed account);
    event RemovedFromBlacklist(address indexed account);
    event TaxFeeUpdated(uint256 oldFee, uint256 newFee);
    event FeeCollectorUpdated(address indexed oldCollector, address indexed newCollector);

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        // Защищаем базовый контракт от прямой инициализации
        _disableInitializers();
    }

    /**
     * @dev Заменяет конструктор для прокси.
     */
    function initialize(address initialOwner, address _feeCollector) public initializer {
        __ERC20_init("Indian Rupee Stablecoin", "INRS");
        __ERC20Burnable_init();
        __ERC20Permit_init("Indian Rupee Stablecoin");
        __Pausable_init();
        __Ownable2Step_init();

        feeCollector = _feeCollector;
        taxFee = 0; // Начинаем с 0% комиссии
        _transferOwnership(initialOwner);
    }

    // --- Функции управления (Admin) ---

    function mint(address to, uint256 amount) external onlyOwner {
        _mint(to, amount);
    }

    function pause() external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }

    function addToBlacklist(address account) external onlyOwner {
        _blacklist[account] = true;
        emit AddedToBlacklist(account);
    }

    function removeFromBlacklist(address account) external onlyOwner {
        _blacklist[account] = false;
        emit RemovedFromBlacklist(account);
    }

    function setTaxFee(uint256 _newFee) external onlyOwner {
        require(_newFee <= 500, "Tax too high (>5%)");
        emit TaxFeeUpdated(taxFee, _newFee);
        taxFee = _newFee;
    }

    function setFeeCollector(address _newCollector) external onlyOwner {
        require(_newCollector != address(0), "Zero address");
        emit FeeCollectorUpdated(feeCollector, _newCollector);
        feeCollector = _newCollector;
    }

    // --- Внутренняя логика (Core) ---

    /**
     * @dev Хук перевода с логикой комиссий и черного списка.
     */
    function _update(address from, address to, uint256 value)
        internal
        override
        whenNotPaused
    {
        // 1. Проверка черного списка
        require(!_blacklist[from] && !_blacklist[to], "Blacklisted address");

        // 2. Логика комиссии
        // Комиссия не берется при: минте, берне или если отправитель - владелец/сборщик
        if (from != address(0) && to != address(0) && from != owner() && from != feeCollector) {
            uint256 feeAmount = (value * taxFee) / MAX_BPS;
            
            if (feeAmount > 0) {
                uint256 amountAfterFee = value - feeAmount;
                super._update(from, feeCollector, feeAmount); // Перевод налога
                super._update(from, to, amountAfterFee);      // Перевод остатка
            } else {
                super._update(from, to, value);
            }
        } else {
            super._update(from, to, value);
        }
    }

    /**
     * @dev Проверка прав на апгрейд (только владелец).
     */
    function _authorizeUpgrade(address newImplementation) internal override onlyOwner {}

    // View функции
    function isBlacklisted(address account) public view returns (bool) {
        return _blacklist[account];
    }

    // Резерв памяти для будущих обновлений (Storage Gap)
    uint256[46] private __gap;
}