// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {EIP712Upgradeable} from "@openzeppelin/contracts-upgradeable/utils/cryptography/EIP712Upgradeable.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

/**
 * @title SubscriptionManager
 * @notice Manages recurring subscription payments in crypto
 * @dev UUPS upgradeable contract for subscription management
 */
contract SubscriptionManager is
    Initializable,
    OwnableUpgradeable,
    EIP712Upgradeable,
    UUPSUpgradeable
{
    using SafeERC20 for IERC20;
    using ECDSA for bytes32;

    // ============ Structs ============

    struct SubscriptionPlan {
        address merchant;           // 商户地址
        address token;              // 支付代币地址
        uint256 amount;             // 每期支付金额
        uint256 interval;           // 支付间隔（秒）
        string name;                // 计划名称
        string description;         // 计划描述
        uint256 trialPeriod;        // 试用期（秒）
        bool isActive;              // 是否激活
        uint256 maxSubscribers;     // 最大订阅数（0 = 无限制）
        uint256 currentSubscribers; // 当前订阅数
    }

    struct Subscription {
        address subscriber;         // 订阅者地址
        bytes32 planId;            // 计划 ID
        uint256 startTime;         // 开始时间
        uint256 nextPaymentTime;   // 下次支付时间
        uint256 endTime;           // 结束时间（0 = 永久）
        uint256 paidCount;         // 已支付次数
        uint256 totalPaid;         // 总支付金额
        bool isActive;             // 是否激活
        bool isCancelled;          // 是否已取消
    }

    // ============ State Variables ============

    mapping(bytes32 => SubscriptionPlan) public plans;
    mapping(bytes32 => Subscription) public subscriptions;
    mapping(address => bytes32[]) public userSubscriptions;      // 用户的所有订阅
    mapping(address => bytes32[]) public merchantPlans;          // 商户的所有计划

    bytes32[] public allPlanIds;
    bytes32[] public allSubscriptionIds;

    uint256 public gracePeriod;  // 宽限期（秒）

    // ============ Events ============

    event PlanCreated(
        bytes32 indexed planId,
        address indexed merchant,
        address token,
        uint256 amount,
        uint256 interval,
        string name
    );

    event PlanUpdated(
        bytes32 indexed planId,
        uint256 amount,
        uint256 interval,
        bool isActive
    );

    event SubscriptionCreated(
        bytes32 indexed subscriptionId,
        bytes32 indexed planId,
        address indexed subscriber,
        uint256 startTime,
        uint256 nextPaymentTime
    );

    event PaymentExecuted(
        bytes32 indexed subscriptionId,
        bytes32 indexed planId,
        address indexed subscriber,
        uint256 amount,
        uint256 nextPaymentTime
    );

    event SubscriptionCancelled(
        bytes32 indexed subscriptionId,
        bytes32 indexed planId,
        address indexed subscriber
    );

    event SubscriptionPaused(
        bytes32 indexed subscriptionId,
        bytes32 indexed planId,
        address indexed subscriber
    );

    event SubscriptionResumed(
        bytes32 indexed subscriptionId,
        bytes32 indexed planId,
        address indexed subscriber
    );

    // ============ Errors ============

    error PlanNotFound(bytes32 planId);
    error PlanNotActive(bytes32 planId);
    error PlanMaxSubscribersReached(bytes32 planId);
    error SubscriptionNotFound(bytes32 subscriptionId);
    error SubscriptionNotActive(bytes32 subscriptionId);
    error SubscriptionAlreadyActive(bytes32 subscriptionId);
    error NotAuthorized(address caller);
    error PaymentNotDue(bytes32 subscriptionId, uint256 nextPaymentTime);
    error InsufficientAllowance(uint256 required, uint256 actual);
    error InsufficientBalance(uint256 required, uint256 actual);

    // ============ Initializer ============

    /// @custom:oz-upgrades-unsafe-allow constructor
    constructor() {
        _disableInitializers();
    }

    function initialize(address initialOwner) public initializer {
        __Ownable_init(initialOwner);
        __EIP712_init("StargatePay Subscription", "1");
        gracePeriod = 3 days; // 默认 3 天宽限期
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}

    // ============ Plan Management ============

    /**
     * @notice 创建订阅计划
     * @param token 支付代币地址
     * @param amount 每期支付金额
     * @param interval 支付间隔（秒）
     * @param name 计划名称
     * @param description 计划描述
     * @param trialPeriod 试用期（秒，0 = 无试用期）
     * @param maxSubscribers 最大订阅数（0 = 无限制）
     */
    function createPlan(
        address token,
        uint256 amount,
        uint256 interval,
        string calldata name,
        string calldata description,
        uint256 trialPeriod,
        uint256 maxSubscribers
    ) external returns (bytes32 planId) {
        require(token != address(0), "Invalid token");
        require(amount > 0, "Amount must be > 0");
        require(interval > 0, "Interval must be > 0");

        planId = keccak256(abi.encodePacked(
            msg.sender,
            token,
            amount,
            interval,
            block.timestamp,
            allPlanIds.length
        ));

        plans[planId] = SubscriptionPlan({
            merchant: msg.sender,
            token: token,
            amount: amount,
            interval: interval,
            name: name,
            description: description,
            trialPeriod: trialPeriod,
            isActive: true,
            maxSubscribers: maxSubscribers,
            currentSubscribers: 0
        });

        merchantPlans[msg.sender].push(planId);
        allPlanIds.push(planId);

        emit PlanCreated(planId, msg.sender, token, amount, interval, name);
    }

    /**
     * @notice 更新订阅计划
     */
    function updatePlan(
        bytes32 planId,
        uint256 amount,
        uint256 interval,
        bool isActive
    ) external {
        SubscriptionPlan storage plan = plans[planId];
        if (plan.merchant == address(0)) revert PlanNotFound(planId);
        if (plan.merchant != msg.sender) revert NotAuthorized(msg.sender);

        if (amount > 0) plan.amount = amount;
        if (interval > 0) plan.interval = interval;
        plan.isActive = isActive;

        emit PlanUpdated(planId, amount, interval, isActive);
    }

    // ============ Subscription Management ============

    /**
     * @notice 订阅计划
     * @param planId 计划 ID
     */
    function subscribe(bytes32 planId) external returns (bytes32 subscriptionId) {
        SubscriptionPlan storage plan = plans[planId];
        if (plan.merchant == address(0)) revert PlanNotFound(planId);
        if (!plan.isActive) revert PlanNotActive(planId);
        if (plan.maxSubscribers > 0 && plan.currentSubscribers >= plan.maxSubscribers) {
            revert PlanMaxSubscribersReached(planId);
        }

        // 检查是否已经订阅
        subscriptionId = keccak256(abi.encodePacked(msg.sender, planId));
        Subscription storage existing = subscriptions[subscriptionId];
        if (existing.isActive && !existing.isCancelled) {
            revert SubscriptionAlreadyActive(subscriptionId);
        }

        uint256 startTime = block.timestamp;
        uint256 nextPaymentTime = startTime + plan.trialPeriod;

        // 如果没有试用期，立即需要支付
        if (plan.trialPeriod == 0) {
            nextPaymentTime = startTime;
        }

        subscriptions[subscriptionId] = Subscription({
            subscriber: msg.sender,
            planId: planId,
            startTime: startTime,
            nextPaymentTime: nextPaymentTime,
            endTime: 0,
            paidCount: 0,
            totalPaid: 0,
            isActive: true,
            isCancelled: false
        });

        userSubscriptions[msg.sender].push(subscriptionId);
        allSubscriptionIds.push(subscriptionId);
        plan.currentSubscribers++;

        emit SubscriptionCreated(subscriptionId, planId, msg.sender, startTime, nextPaymentTime);
    }

    /**
     * @notice 执行订阅支付
     * @param subscriptionId 订阅 ID
     */
    function executePayment(bytes32 subscriptionId) external {
        Subscription storage subscription = subscriptions[subscriptionId];
        if (subscription.subscriber == address(0)) revert SubscriptionNotFound(subscriptionId);
        if (!subscription.isActive || subscription.isCancelled) {
            revert SubscriptionNotActive(subscriptionId);
        }

        SubscriptionPlan storage plan = plans[subscription.planId];

        // 检查是否到期
        if (block.timestamp < subscription.nextPaymentTime) {
            revert PaymentNotDue(subscriptionId, subscription.nextPaymentTime);
        }

        // 检查授权和余额
        uint256 allowance = IERC20(plan.token).allowance(subscription.subscriber, address(this));
        if (allowance < plan.amount) {
            revert InsufficientAllowance(plan.amount, allowance);
        }

        uint256 balance = IERC20(plan.token).balanceOf(subscription.subscriber);
        if (balance < plan.amount) {
            revert InsufficientBalance(plan.amount, balance);
        }

        // 执行转账
        IERC20(plan.token).safeTransferFrom(
            subscription.subscriber,
            plan.merchant,
            plan.amount
        );

        // 更新订阅状态
        subscription.nextPaymentTime = block.timestamp + plan.interval;
        subscription.paidCount++;
        subscription.totalPaid += plan.amount;

        emit PaymentExecuted(
            subscriptionId,
            subscription.planId,
            subscription.subscriber,
            plan.amount,
            subscription.nextPaymentTime
        );
    }

    /**
     * @notice 批量执行订阅支付
     * @param subscriptionIds 订阅 ID 数组
     */
    function executePayments(bytes32[] calldata subscriptionIds) external {
        for (uint256 i = 0; i < subscriptionIds.length; i++) {
            // 忽略失败的支付，继续处理其他的
            try this.executePayment(subscriptionIds[i]) {
                // 支付成功
            } catch {
                // 支付失败，继续下一个
            }
        }
    }

    /**
     * @notice 取消订阅
     */
    function cancelSubscription(bytes32 subscriptionId) external {
        Subscription storage subscription = subscriptions[subscriptionId];
        if (subscription.subscriber == address(0)) revert SubscriptionNotFound(subscriptionId);

        // 只有订阅者或商户可以取消
        SubscriptionPlan storage plan = plans[subscription.planId];
        if (subscription.subscriber != msg.sender && plan.merchant != msg.sender) {
            revert NotAuthorized(msg.sender);
        }

        subscription.isCancelled = true;
        subscription.isActive = false;
        plan.currentSubscribers--;

        emit SubscriptionCancelled(subscriptionId, subscription.planId, subscription.subscriber);
    }

    /**
     * @notice 暂停订阅
     */
    function pauseSubscription(bytes32 subscriptionId) external {
        Subscription storage subscription = subscriptions[subscriptionId];
        if (subscription.subscriber == address(0)) revert SubscriptionNotFound(subscriptionId);
        if (subscription.subscriber != msg.sender) revert NotAuthorized(msg.sender);

        subscription.isActive = false;

        emit SubscriptionPaused(subscriptionId, subscription.planId, subscription.subscriber);
    }

    /**
     * @notice 恢复订阅
     */
    function resumeSubscription(bytes32 subscriptionId) external {
        Subscription storage subscription = subscriptions[subscriptionId];
        if (subscription.subscriber == address(0)) revert SubscriptionNotFound(subscriptionId);
        if (subscription.subscriber != msg.sender) revert NotAuthorized(msg.sender);
        if (subscription.isCancelled) revert SubscriptionNotActive(subscriptionId);

        subscription.isActive = true;

        emit SubscriptionResumed(subscriptionId, subscription.planId, subscription.subscriber);
    }

    // ============ View Functions ============

    function getPlan(bytes32 planId) external view returns (SubscriptionPlan memory) {
        return plans[planId];
    }

    function getSubscription(bytes32 subscriptionId) external view returns (Subscription memory) {
        return subscriptions[subscriptionId];
    }

    function getUserSubscriptions(address user) external view returns (bytes32[] memory) {
        return userSubscriptions[user];
    }

    function getMerchantPlans(address merchant) external view returns (bytes32[] memory) {
        return merchantPlans[merchant];
    }

    function getAllPlanIds() external view returns (bytes32[] memory) {
        return allPlanIds;
    }

    function getAllSubscriptionIds() external view returns (bytes32[] memory) {
        return allSubscriptionIds;
    }

    /**
     * @notice 获取待支付的订阅列表
     * @param subscriptionIds 订阅 ID 数组
     */
    function getDuePayments(bytes32[] calldata subscriptionIds)
        external
        view
        returns (bytes32[] memory dueSubscriptionIds)
    {
        uint256 count = 0;

        // 第一次遍历：计算数量
        for (uint256 i = 0; i < subscriptionIds.length; i++) {
            Subscription storage subscription = subscriptions[subscriptionIds[i]];
            if (subscription.isActive &&
                !subscription.isCancelled &&
                block.timestamp >= subscription.nextPaymentTime) {
                count++;
            }
        }

        // 创建数组
        dueSubscriptionIds = new bytes32[](count);
        count = 0;

        // 第二次遍历：填充数组
        for (uint256 i = 0; i < subscriptionIds.length; i++) {
            Subscription storage subscription = subscriptions[subscriptionIds[i]];
            if (subscription.isActive &&
                !subscription.isCancelled &&
                block.timestamp >= subscription.nextPaymentTime) {
                dueSubscriptionIds[count] = subscriptionIds[i];
                count++;
            }
        }

        return dueSubscriptionIds;
    }

    // ============ Admin Functions ============

    function setGracePeriod(uint256 _gracePeriod) external onlyOwner {
        gracePeriod = _gracePeriod;
    }

    function version() external pure returns (string memory) {
        return "1.0.0";
    }
}
