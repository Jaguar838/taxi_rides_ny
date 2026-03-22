// SPDX-License-Identifier: MIT
pragma solidity ^0.8.31;

import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol"; // Добавлено по совету аудитора

interface IINRStablecoin is IERC20 {
    function isBlacklisted(address account) external view returns (bool);
}

contract INRStaking is Ownable, ReentrancyGuard, Pausable {
    using SafeERC20 for IERC20;
    using SafeERC20 for IINRStablecoin;

    error AmountZero();
    error InsufficientBalance();
    error NotBlacklisted();
    error BlacklistedUser();
    error RewardRateTooHigh();
    error IdenticalTokens();
    error PeriodNotFinished();
    error FlashLoanDetected(); // Новая ошибка
    error InsufficientRewardBalance(); // Новая ошибка

    uint256 private constant PRECISION = 1e18;
    uint256 public constant MAX_REWARD_RATE = 1e21; // Уменьшено до 1000 токенов/сек

    IINRStablecoin public immutable stakingToken;
    IERC20 public immutable rewardToken;

    uint256 public totalSupply;
    uint256 public rewardRate;
    uint256 public lastUpdateTime;
    uint256 public rewardPerTokenStored;
    uint256 public periodFinish;
    uint256 public rewardsDuration = 7 days;

    mapping(address => uint256) public _balances;
    mapping(address => uint256) public rewards;
    mapping(address => uint256) public userRewardPerTokenPaid;
    mapping(address => uint256) public lastStakeBlock; // Защита от флеш-атак

    event Staked(address indexed user, uint256 amount);
    event Withdrawn(address indexed user, uint256 amount);
    event RewardPaid(address indexed user, uint256 reward);
    event RewardAdded(uint256 reward);
    event EmergencySweep(address indexed user, address indexed receiver, uint256 amount);
    event RewardsDurationUpdated(uint256 newDuration); // Новое событие

    constructor(address _stakingToken, address _rewardToken, address initialOwner)
        Ownable(initialOwner)
    {
        if (_stakingToken == _rewardToken) revert IdenticalTokens();
        stakingToken = IINRStablecoin(_stakingToken);
        rewardToken = IERC20(_rewardToken);
    }

    // --- View Functions ---

    function lastTimeRewardApplicable() public view returns (uint256) {
        return block.timestamp < periodFinish ? block.timestamp : periodFinish;
    }

    function rewardPerToken() public view returns (uint256) {
        if (totalSupply == 0) return rewardPerTokenStored;
        return rewardPerTokenStored + (
            (lastTimeRewardApplicable() - lastUpdateTime) * rewardRate * PRECISION / totalSupply
        );
    }

    function earned(address account) public view returns (uint256) {
        return (
            (_balances[account] * (rewardPerToken() - userRewardPerTokenPaid[account]) / PRECISION) + rewards[account]
        );
    }

    // --- Modifiers ---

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

    function stake(uint256 amount) external nonReentrant whenNotPaused updateReward(msg.sender) {
        if (amount == 0) revert AmountZero();
        if (stakingToken.isBlacklisted(msg.sender)) revert BlacklistedUser();

        lastStakeBlock[msg.sender] = block.number; // Фиксируем блок для защиты от флеш-лоана

        uint256 balanceBefore = stakingToken.balanceOf(address(this));
        stakingToken.safeTransferFrom(msg.sender, address(this), amount);
        uint256 actualAmount = stakingToken.balanceOf(address(this)) - balanceBefore;

        _balances[msg.sender] += actualAmount;
        totalSupply += actualAmount;
        emit Staked(msg.sender, actualAmount);
    }

    function withdraw(uint256 amount) public nonReentrant updateReward(msg.sender) {
        if (amount == 0) revert AmountZero();
        if (amount > _balances[msg.sender]) revert InsufficientBalance();
        if (lastStakeBlock[msg.sender] == block.number) revert FlashLoanDetected(); // Защита

        totalSupply -= amount;
        _balances[msg.sender] -= amount;
        stakingToken.safeTransfer(msg.sender, amount);
        emit Withdrawn(msg.sender, amount);
    }

    function getReward() public nonReentrant whenNotPaused updateReward(msg.sender) {
        uint256 reward = rewards[msg.sender];
        if (reward > 0) {
            rewards[msg.sender] = 0;
            rewardToken.safeTransfer(msg.sender, reward);
            emit RewardPaid(msg.sender, reward);
        }
    }

    // --- Admin Functions ---

    function notifyRewardAmount(uint256 reward) external onlyOwner updateReward(address(0)) {
        // Проверка баланса (Критическое замечание аудитора)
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

    function emergencySweep(address user, address receiver) external onlyOwner nonReentrant {
        if (!stakingToken.isBlacklisted(user)) revert NotBlacklisted();
        if (stakingToken.isBlacklisted(receiver)) revert BlacklistedUser(); // Проверка получателя
        
        uint256 amount = _balances[user];
        if (amount == 0) revert AmountZero();

        _balances[user] = 0;
        totalSupply -= amount;
        rewards[user] = 0;
        userRewardPerTokenPaid[user] = 0;

        stakingToken.safeTransfer(receiver, amount);
        emit EmergencySweep(user, receiver, amount);
    }

    function pause() external onlyOwner { _pause(); }
    function unpause() external onlyOwner { _unpause(); }

    function setRewardsDuration(uint256 _duration) external onlyOwner {
        if (block.timestamp <= periodFinish) revert PeriodNotFinished();
        rewardsDuration = _duration;
        emit RewardsDurationUpdated(_duration);
    }
}