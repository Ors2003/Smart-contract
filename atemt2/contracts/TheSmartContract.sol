// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

/**
 * @title CommunityReliefPool - Finance Inclusive
 * @notice Community mutual fund with automatic climate-trigger disbursement
 * @dev School project demonstrating blockchain-based microinsurance
 */

contract CommunityReliefPool {
    
    
    address public admin;
    address public fundManager;
    address public oracle;
    
    uint256 public totalPoolBalance;
    uint256 public minimumContribution;
    uint256 public contributionFrequencyDays;
    uint256 public disbursementPercentage;
    uint256 public totalMembers;
    uint256 public totalContributionsReceived;
    uint256 public totalDisbursed;
    
    bool public paused;
        
    struct Member {
        uint256 totalContributed;
        uint256 lastContributionTime;
        uint256 contributionCount;
        uint256 totalReceived;
        bool isActive;
        bool exists;
    }
    
    struct TriggerEvent {
        string eventType; // "drought", "heatwave", "flood", "heatstroke"
        string location;
        uint256 severity; // 1-10 scale
        uint256 timestamp;
        bool validated;
        bool distributed;
        uint256 amountDistributed;
        uint256 membersAffected;
    }
    
    
    mapping(address => Member) public members;
    mapping(bytes32 => TriggerEvent) public triggerEvents;
    
    address[] public memberAddresses;
    bytes32[] public eventIds;
    
    
    event MemberAdded(address indexed member, uint256 timestamp);
    event ContributionMade(address indexed member, uint256 amount, uint256 timestamp);
    event TriggerValidated(bytes32 indexed eventId, string eventType, uint256 severity, uint256 timestamp);
    event FundsDistributed(bytes32 indexed eventId, uint256 totalAmount, uint256 memberCount);
    event MemberDisbursed(address indexed member, uint256 amount, bytes32 eventId);
    event ParametersUpdated(string parameter, uint256 newValue);
    event RoleGranted(string role, address indexed account);
    event EmergencyPaused(address indexed by, uint256 timestamp);
    event EmergencyUnpaused(address indexed by, uint256 timestamp);
    
    
    modifier onlyAdmin() {
        require(msg.sender == admin, "Only admin");
        _;
    }
    
    modifier onlyFundManager() {
        require(msg.sender == fundManager || msg.sender == admin, "Only fund manager or admin");
        _;
    }
    
    modifier onlyOracle() {
        require(msg.sender == oracle || msg.sender == admin, "Only oracle or admin");
        _;
    }
    
    modifier whenNotPaused() {
        require(!paused, "Contract is paused");
        _;
    }
    
    modifier whenPaused() {
        require(paused, "Contract is not paused");
        _;
    }
    
    
    constructor(
        uint256 _minimumContribution,
        uint256 _contributionFrequencyDays,
        uint256 _disbursementPercentage
    ) {
        require(_disbursementPercentage <= 100, "Percentage cannot exceed 100");
        require(_minimumContribution > 0, "Minimum contribution must be positive");
        
        admin = msg.sender;
        fundManager = msg.sender;
        oracle = msg.sender;
        
        minimumContribution = _minimumContribution;
        contributionFrequencyDays = _contributionFrequencyDays;
        disbursementPercentage = _disbursementPercentage;
        
        paused = false;
    }
    
    
    function contribute() external payable whenNotPaused {
        require(msg.value >= minimumContribution, "Below minimum contribution");
        
        Member storage member = members[msg.sender];
        
        if (member.exists) {
            require(
                block.timestamp >= member.lastContributionTime + (contributionFrequencyDays * 1 days),
                "Contribution too soon"
            );
        } else {
            memberAddresses.push(msg.sender);
            member.exists = true;
            totalMembers++;
            emit MemberAdded(msg.sender, block.timestamp);
        }
        
        member.totalContributed += msg.value;
        member.lastContributionTime = block.timestamp;
        member.contributionCount++;
        member.isActive = true;
        
        totalPoolBalance += msg.value;
        totalContributionsReceived += msg.value;
        
        emit ContributionMade(msg.sender, msg.value, block.timestamp);
    }
    
    function validateTrigger(
        bytes32 eventId,
        string memory eventType,
        string memory location,
        uint256 severity
    ) external onlyOracle whenNotPaused {
        require(!triggerEvents[eventId].validated, "Event already validated");
        require(severity >= 1 && severity <= 10, "Severity must be 1-10");
        
        triggerEvents[eventId] = TriggerEvent({
            eventType: eventType,
            location: location,
            severity: severity,
            timestamp: block.timestamp,
            validated: true,
            distributed: false,
            amountDistributed: 0,
            membersAffected: 0
        });
        
        eventIds.push(eventId);
        
        emit TriggerValidated(eventId, eventType, severity, block.timestamp);
    }
    
    function distribute(bytes32 eventId) external onlyFundManager whenNotPaused {
        TriggerEvent storage trigger = triggerEvents[eventId];
        
        require(trigger.validated, "Event not validated");
        require(!trigger.distributed, "Already distributed");
        require(totalPoolBalance > 0, "Pool is empty");
        
        uint256 distributionAmount = (totalPoolBalance * disbursementPercentage) / 100;
        require(distributionAmount > 0, "Distribution amount too small");
        
        uint256 activeMembers = _countActiveMembers();
        require(activeMembers > 0, "No active members");
        
        uint256 amountPerMember = distributionAmount / activeMembers;
        require(amountPerMember > 0, "Amount per member too small");
        
        uint256 actualDistributed = 0;
        uint256 membersReceived = 0;
        
        for (uint256 i = 0; i < memberAddresses.length; i++) {
            address memberAddr = memberAddresses[i];
            Member storage member = members[memberAddr];
            
            if (member.isActive && member.exists) {
                (bool success, ) = payable(memberAddr).call{value: amountPerMember}("");
                
                if (success) {
                    member.totalReceived += amountPerMember;
                    actualDistributed += amountPerMember;
                    membersReceived++;
                    
                    emit MemberDisbursed(memberAddr, amountPerMember, eventId);
                }
            }
        }
        
        totalPoolBalance -= actualDistributed;
        totalDisbursed += actualDistributed;
        
        trigger.distributed = true;
        trigger.amountDistributed = actualDistributed;
        trigger.membersAffected = membersReceived;
        
        emit FundsDistributed(eventId, actualDistributed, membersReceived);
    }
    
    function auditPool() external view returns (
        uint256 poolBalance,
        uint256 activeMemberCount,
        uint256 totalMemberCount,
        uint256 totalContributions,
        uint256 totalDistributed,
        uint256 eventCount,
        bool isPaused
    ) {
        return (
            totalPoolBalance,
            _countActiveMembers(),
            totalMembers,
            totalContributionsReceived,
            totalDisbursed,
            eventIds.length,
            paused
        );
    }
    
    
    function _countActiveMembers() internal view returns (uint256) {
        uint256 count = 0;
        for (uint256 i = 0; i < memberAddresses.length; i++) {
            if (members[memberAddresses[i]].isActive && members[memberAddresses[i]].exists) {
                count++;
            }
        }
        return count;
    }
    
}