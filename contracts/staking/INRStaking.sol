// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title IINRStablecoin
 * @dev Интерфейс нашего стейблкоина с функцией проверки черного списка.
 */
interface IINRStablecoin is IERC20 {
    function isBlacklisted(address account) external view returns (bool);
}

/**
 * @title INRStaking
 * @dev Контракт стекинга с плавающим периодом наград и защитой от налогов токена.
 */
contract INRStaking is Ownable, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using SafeERC20 for IINRStablecoin; // КЛЮЧЕВАЯ ПРАВКА: привязка библиотеки к интерфейсу

    // Ошибки (Custom Errors) для экономии газа
    error AmountZero();
    error InsufficientBalance();
    error NotBlacklisted();
    error RewardRateTooHigh();

    IINRStablecoin public immutable stakingToken;
    IERC20 public immutable rewardToken;

    uint256 public totalSupply;
    uint256 public rewardRate;
    uint256 public lastUpdateTime;
    uint256 public rewardPerTokenStored;
    
    // Управление периодом наград
    uint256 public periodFinish;
    uint256 public rewardsDuration = 7 days;

    mapping(address => uint256) public _balances;
    mapping(address => uint256) public rewards;
    mapping(address => uint256) public userRewardPerTokenPaid;

    // События
    event Staked(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event RewardPaid(address indexed user, uint256 reward);
    event RewardAdded(uint256 reward);
    event EmergencySweep(address indexed user, address indexed admin, uint256 amount);

    constructor(address _stakingToken, address _rewardToken, address initialOwner)
        Ownable(initialOwner)
    {
        stakingToken = IINRStablecoin(_stakingToken);
        rewardToken = IERC20(_rewardToken);
    }

    // --- Математическая логика ---

    function lastTimeRewardApplicable() public view returns (uint256) {
        return block.timestamp < periodFinish ? block.timestamp : periodFinish;
    }

    function rewardPerToken() public view returns (uint256) {
        if (totalSupply == 0) return rewardPerTokenStored;
        return rewardPerTokenStored + (
            (lastTimeRewardApplicable() - lastUpdateTime) * rewardRate * 1e18 / totalSupply
        );
    }

    function earned(address account) public view returns (uint256) {
        return (
            (_balances[account] * (rewardPerToken() - userRewardPerTokenPaid[account]) / 1e18) + rewards[account]
        );
    }

    modifier updateReward(address account) {
        rewardPerTokenStored = rewardPerToken();
        lastUpdateTime = lastTimeRewardApplicable();
        if (account != address(0)) {
            rewards[account] = earned(account);
            userRewardPerTokenPaid[account] = rewardPerTokenStored;
        }
        _;
    }

    // --- Основные функции пользователей ---

    /**
     * @dev Внесение токенов в стекинг. Учитывает налог (Tax Fee) основного контракта токена.
     */
    function stake(uint256 amount) external nonReentrant updateReward(msg.sender) {
        if (amount == 0) revert AmountZero();

        uint256 balanceBefore = stakingToken.balanceOf(address(this));
        
        // Используем safeTransferFrom, теперь это корректно компилируется
        stakingToken.safeTransferFrom(msg.sender, address(this), amount);
        
        // Рассчитываем реальную сумму, которая дошла до контракта (минус налог токена)
        uint256 actualAmount = stakingToken.balanceOf(address(this)) - balanceBefore;

        _balances[msg.sender] += actualAmount;
        totalSupply += actualAmount;
        emit Staked(msg.sender, actualAmount);
    }

    function withdraw(uint256 amount) public nonReentrant updateReward(msg.sender) {
        if (amount == 0) revert AmountZero();
        if (amount > _balances[msg.sender]) revert InsufficientBalance();

        totalSupply -= amount;
        _balances[msg.sender] -= amount;
        stakingToken.safeTransfer(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    function getReward() public nonReentrant updateReward(msg.sender) {
        uint256 reward = rewards[msg.sender];
        if (reward > 0) {
            rewards[msg.sender] = 0;
            rewardToken.safeTransfer(msg.sender, reward);
            emit RewardPaid(msg.sender, reward);
        }
    }

    function exit() external {
        getReward();
        withdraw(_balances[msg.sender]);
    }

    // --- Функции администратора ---

    /**
     * @dev Добавление токенов наград. Распределяет сумму на 7 дней.
     */
    function notifyRewardAmount(uint256 reward) external onlyOwner updateReward(address(0)) {
        if (block.timestamp >= periodFinish) {
            rewardRate = reward / rewardsDuration;
        } else {
            uint256 remaining = periodFinish - block.timestamp;
            uint256 leftover = remaining * rewardRate;
            rewardRate = (reward + leftover) / rewardsDuration;
        }

        uint256 balance = rewardToken.balanceOf(address(this));
        if (rewardRate > balance / rewardsDuration) revert RewardRateTooHigh();

        lastUpdateTime = block.timestamp;
        periodFinish = block.timestamp + rewardsDuration;
        emit RewardAdded(reward);
    }

    /**
     * @dev Принудительное изъятие средств у заблокированного пользователя.
     */
    function emergencySweep(address user, address receiver) external onlyOwner nonReentrant {
        if (!stakingToken.isBlacklisted(user)) revert NotBlacklisted();
        
        uint256 amount = _balances[user];
        if (amount == 0) revert AmountZero();

        _balances[user] = 0;
        totalSupply -= amount;
        rewards[user] = 0;
        userRewardPerTokenPaid[user] = 0;

        stakingToken.safeTransfer(receiver, amount);
        emit EmergencySweep(user, receiver, amount);
    }

    /**
     * @dev Возможность изменить длительность периода наград (по умолчанию 7 дней).
     */
    function setRewardsDuration(uint256 _duration) external onlyOwner {
        require(block.timestamp > periodFinish, "Previous period not finished");
        rewardsDuration = _duration;
    }
}