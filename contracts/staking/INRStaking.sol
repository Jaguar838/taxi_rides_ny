// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";

/**
 * @title IINRStablecoin
 * @notice Интерфейс для взаимодействия с основным контрактом INR-S.
 */
interface IINRStablecoin is IERC20 {
    /**
     * @notice Проверяет, находится ли адрес в черном списке.
     * @param account Адрес для проверки.
     * @return true, если адрес заблокирован.
     */
    function isBlacklisted(address account) external view returns (bool);
}

/**
 * @title INRStaking
 * @author Gemini & AI Collaboration
 * @notice Контракт стекинга для токенов INRS с механизмом вознаграждения Synthetix.
 * @dev Реализует защиту от флеш-лоанов, поддержку налогов токена и функции экстренного изъятия.
 */
contract INRStaking is Ownable, ReentrancyGuard, Pausable {
    using SafeERC20 for IERC20;
    using SafeERC20 for IINRStablecoin;

    // --- Errors ---
    error AmountZero();
    error InsufficientBalance();
    error NotBlacklisted();
    error BlacklistedUser();
    error RewardRateTooHigh();
    error IdenticalTokens();
    error PeriodNotFinished();
    error FlashLoanDetected();
    error InsufficientRewardBalance();

    // --- State Variables ---

    /// @dev Точность расчетов для исключения потери данных при делении.
    uint256 private constant PRECISION = 1e18;

    /// @notice Максимально допустимая скорость начисления наград (1000 токенов/сек).
    uint256 public constant MAX_REWARD_RATE = 1e21;

    /// @notice Токен, который пользователи вносят в стекинг.
    IINRStablecoin public immutable stakingToken;

    /// @notice Токен, в котором выплачиваются вознаграждения.
    IERC20 public immutable rewardToken;

    /// @notice Общее количество токенов, находящихся в стекинге.
    uint256 public totalSupply;

    /// @notice Количество наград, распределяемых в секунду.
    uint256 public rewardRate;

    /// @notice Метка времени последнего обновления данных о наградах.
    uint256 public lastUpdateTime;

    /// @notice Накопленное значение наград на одну единицу токена (хранится для оптимизации).
    uint256 public rewardPerTokenStored;

    /// @notice Время окончания текущего периода распределения наград.
    uint256 public periodFinish;

    /// @notice Длительность периода распределения наград (по умолчанию 7 дней).
    uint256 public rewardsDuration = 7 days;

    /// @notice Баланс стекинга каждого пользователя.
    mapping(address => uint256) public _balances;

    /// @notice Накопленные, но еще не выплаченные награды пользователя.
    mapping(address => uint256) public rewards;

    /// @notice Значение rewardPerToken на момент последнего взаимодействия пользователя.
    mapping(address => uint256) public userRewardPerTokenPaid;

    /// @notice Номер блока последнего внесения средств (защита от Flash Loan).
    mapping(address => uint256) public lastStakeBlock;

    // --- Events ---
    event Staked(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event RewardPaid(address indexed user, uint256 reward);
    event RewardAdded(uint256 reward);
    event EmergencySweep(address indexed user, address indexed receiver, uint256 amount);
    event RewardsDurationUpdated(uint256 newDuration);

    /**
     * @param _stakingToken Адрес токена для стекинга.
     * @param _rewardToken Адрес токена вознаграждения.
     * @param initialOwner Адрес администратора контракта.
     */
    constructor(address _stakingToken, address _rewardToken, address initialOwner)
        Ownable(initialOwner)
    {
        if (_stakingToken == _rewardToken) revert IdenticalTokens();
        stakingToken = IINRStablecoin(_stakingToken);
        rewardToken = IERC20(_rewardToken);
    }

    // --- View Functions ---

    /**
     * @notice Возвращает метку времени, актуальную для расчета наград.
     * @return Текущее время или время окончания периода (смотря что меньше).
     */
    function lastTimeRewardApplicable() public view returns (uint256) {
        return block.timestamp < periodFinish ? block.timestamp : periodFinish;
    }

    /**
     * @notice Рассчитывает текущее значение накопленных наград на один токен в стекинге.
     * @return Рассчитанное значение с учетом PRECISION.
     */
    function rewardPerToken() public view returns (uint256) {
        if (totalSupply == 0) return rewardPerTokenStored;
        return rewardPerTokenStored + (
            (lastTimeRewardApplicable() - lastUpdateTime) * rewardRate * PRECISION / totalSupply
        );
    }

    /**
     * @notice Рассчитывает общую сумму заработанных наград для конкретного аккаунта.
     * @param account Адрес пользователя.
     * @return Количество заработанных токенов вознаграждения.
     */
    function earned(address account) public view returns (uint256) {
        return (
            (_balances[account] * (rewardPerToken() - userRewardPerTokenPaid[account]) / PRECISION) + rewards[account]
        );
    }

    // --- Modifiers ---

    /**
     * @dev Обновляет состояние наград для аккаунта перед выполнением логики функции.
     */
    modifier updateReward(address account) {
        rewardPerTokenStored = rewardPerToken();
        lastUpdateTime = lastTimeRewardApplicable();
        if (account != address(0)) {
            rewards[account] = earned(account);
            userRewardPerTokenPaid[account] = rewardPerTokenStored;
        }
        _;
    }

    // --- User Functions ---

    /**
     * @notice Вносит токены в стекинг.
     * @dev Учитывает возможные комиссии (налоги) при переводе токена. Записывает блок для защиты от флеш-лоанов.
     * @param amount Количество токенов для внесения.
     */
    function stake(uint256 amount) external nonReentrant whenNotPaused updateReward(msg.sender) {
        if (amount == 0) revert AmountZero();
        if (stakingToken.isBlacklisted(msg.sender)) revert BlacklistedUser();

        lastStakeBlock[msg.sender] = block.number;

        uint256 balanceBefore = stakingToken.balanceOf(address(this));
        stakingToken.safeTransferFrom(msg.sender, address(this), amount);
        uint256 actualAmount = stakingToken.balanceOf(address(this)) - balanceBefore;

        _balances[msg.sender] += actualAmount;
        totalSupply += actualAmount;
        emit Staked(msg.sender, actualAmount);
    }

    /**
     * @notice Выводит токены из стекинга.
     * @dev Запрещает вывод в том же блоке, где было совершено внесение (защита от Flash Loan).
     * @param amount Количество токенов для вывода.
     */
    function withdraw(uint256 amount) public nonReentrant updateReward(msg.sender) {
        if (amount == 0) revert AmountZero();
        if (amount > _balances[msg.sender]) revert InsufficientBalance();
        if (lastStakeBlock[msg.sender] == block.number) revert FlashLoanDetected();

        totalSupply -= amount;
        _balances[msg.sender] -= amount;
        stakingToken.safeTransfer(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    /**
     * @notice Переводит все заработанные награды на кошелек пользователя.
     */
    function getReward() public nonReentrant whenNotPaused updateReward(msg.sender) {
        uint256 reward = rewards[msg.sender];
        if (reward > 0) {
            rewards[msg.sender] = 0;
            rewardToken.safeTransfer(msg.sender, reward);
            emit RewardPaid(msg.sender, reward);
        }
    }

    // --- Admin Functions ---

    /**
     * @notice Загружает бюджет наград и рассчитывает rewardRate.
     * @dev Требует предварительного перевода токенов вознаграждения на контракт.
     * @param reward Сумма наград для распределения в течение rewardsDuration.
     */
    function notifyRewardAmount(uint256 reward) external onlyOwner updateReward(address(0)) {
        if (rewardToken.balanceOf(address(this)) < reward) revert InsufficientRewardBalance();

        if (block.timestamp >= periodFinish) {
            rewardRate = reward / rewardsDuration;
        } else {
            uint256 remaining = periodFinish - block.timestamp;
            uint256 leftover = remaining * rewardRate;
            rewardRate = (reward + leftover) / rewardsDuration;
        }

        if (rewardRate > MAX_REWARD_RATE) revert RewardRateTooHigh();

        lastUpdateTime = block.timestamp;
        periodFinish = block.timestamp + rewardsDuration;
        emit RewardAdded(reward);
    }

    /**
     * @notice Принудительно изымает средства заблокированного пользователя.
     * @dev Только для адресов, находящихся в черном списке основного токена.
     * @param user Адрес заблокированного пользователя.
     * @param receiver Адрес для получения изъятых средств (не должен быть в черном списке).
     */
    function emergencySweep(address user, address receiver) external onlyOwner nonReentrant {
        if (!stakingToken.isBlacklisted(user)) revert NotBlacklisted();
        if (stakingToken.isBlacklisted(receiver)) revert BlacklistedUser();
        
        uint256 amount = _balances[user];
        if (amount == 0) revert AmountZero();

        _balances[user] = 0;
        totalSupply -= amount;
        rewards[user] = 0;
        userRewardPerTokenPaid[user] = 0;

        stakingToken.safeTransfer(receiver, amount);
        emit EmergencySweep(user, receiver, amount);
    }

    /** @notice Ставит контракт на паузу (запрещает stake и getReward). */
    function pause() external onlyOwner { _pause(); }

    /** @notice Снимает контракт с паузы. */
    function unpause() external onlyOwner { _unpause(); }

    /**
     * @notice Устанавливает новую длительность периода распределения наград.
     * @dev Можно вызвать только после завершения текущего периода.
     * @param _duration Новая длительность в секундах.
     */
    function setRewardsDuration(uint256 _duration) external onlyOwner {
        if (block.timestamp <= periodFinish) revert PeriodNotFinished();
        rewardsDuration = _duration;
        emit RewardsDurationUpdated(_duration);
    }
}