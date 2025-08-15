// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/**
 * Blockchain-Based Transparent Charity Donation Platform (eCharityChain)
 * - Owner (admin) verifies charities
 * - Verified charities create campaigns
 * - Donors donate (payable) to a specific campaign
 * - Charities request withdrawals; owner approves; charity executes
 * - All major actions emit events for transparency 
 */

contract Ownable {
    address public owner;
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);

    constructor() {
        owner = msg.sender;
        emit OwnershipTransferred(address(0), msg.sender);
    }

    modifier onlyOwner() {
        require(msg.sender == owner, "Only owner");
        _;
    }

    function transferOwnership(address newOwner) external onlyOwner {
        require(newOwner != address(0), "Zero address");
        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }
}

contract ReentrancyGuard {
    uint256 private locked = 1;
    modifier nonReentrant() {
        require(locked == 1, "Reentrancy");
        locked = 2;
        _;
        locked = 1;
    }
}

contract CharityDonation is Ownable, ReentrancyGuard {
    // ------- Data models -------
    struct Charity {
        string name;
        address payout;   // where funds are withdrawn to
        bool verified;
    }

    struct Campaign {
        uint256 id;
        address charity;  // charity address
        string title;
        string description;
        uint256 goal;     // optional goal amount (wei). 0 = no goal
        uint256 totalDonations;
        bool active;
    }

    struct WithdrawalRequest {
        uint256 id;
        uint256 campaignId;
        address charity;
        uint256 amount;
        bool approved;
        bool executed;
    }

    struct Donation {
        address donor;
        uint256 amount;
        uint256 timestamp;
    }

    // ------- Storage -------
    mapping(address => Charity) public charities;
    mapping(uint256 => Campaign) public campaigns;
    mapping(uint256 => Donation[]) public donationsByCampaign;

    mapping(uint256 => WithdrawalRequest) public withdrawals;
    uint256 public nextCampaignId = 1;
    uint256 public nextWithdrawalId = 1;

    // ------- Events (for transparency) -------
    event CharityRegistered(address indexed charity, string name, address payout);
    event CharityVerified(address indexed charity, bool verified);
    event CampaignCreated(uint256 indexed id, address indexed charity, string title, uint256 goal);
    event Donated(uint256 indexed campaignId, address indexed donor, uint256 amount);
    event WithdrawalRequested(uint256 indexed requestId, uint256 indexed campaignId, address indexed charity, uint256 amount);
    event WithdrawalApproved(uint256 indexed requestId);
    event WithdrawalExecuted(uint256 indexed requestId, address to, uint256 amount);
    event CampaignStatusUpdated(uint256 indexed id, bool active);

    // ------- Charity/Admin functions -------
    function registerCharity(string calldata name, address payout) external {
        require(payout != address(0), "Invalid payout");
        Charity storage c = charities[msg.sender];
        require(bytes(c.name).length == 0, "Already registered");
        c.name = name;
        c.payout = payout;
        // verified = false by default; owner will verify
        emit CharityRegistered(msg.sender, name, payout);
    }

    function setCharityVerification(address charityAddr, bool verified) external onlyOwner {
        require(bytes(charities[charityAddr].name).length != 0, "Not registered");
        charities[charityAddr].verified = verified;
        emit CharityVerified(charityAddr, verified);
    }

    // ------- Campaign functions (charity) -------
    function createCampaign(string calldata title, string calldata description, uint256 goal) external {
        Charity storage c = charities[msg.sender];
        require(c.verified, "Charity not verified");
        uint256 id = nextCampaignId++;
        campaigns[id] = Campaign({
            id: id,
            charity: msg.sender,
            title: title,
            description: description,
            goal: goal,
            totalDonations: 0,
            active: true
        });
        emit CampaignCreated(id, msg.sender, title, goal);
    }

    function setCampaignActive(uint256 campaignId, bool active) external {
        Campaign storage cp = campaigns[campaignId];
        require(cp.charity == msg.sender, "Not your campaign");
        cp.active = active;
        emit CampaignStatusUpdated(campaignId, active);
    }

    // ------- Donor functions -------
    function donate(uint256 campaignId) external payable nonReentrant {
        Campaign storage cp = campaigns[campaignId];
        require(cp.active, "Campaign inactive");
        require(charities[cp.charity].verified, "Charity not verified");
        require(msg.value > 0, "No value");

        cp.totalDonations += msg.value;
        donationsByCampaign[campaignId].push(Donation(msg.sender, msg.value, block.timestamp));
        emit Donated(campaignId, msg.sender, msg.value);
    }

    function getDonations(uint256 campaignId) external view returns (Donation[] memory) {
        return donationsByCampaign[campaignId];
    }

    // ------- Withdrawal flow: request -> approve -> execute -------
    function requestWithdrawal(uint256 campaignId, uint256 amount) external {
        Campaign storage cp = campaigns[campaignId];
        require(cp.charity == msg.sender, "Not your campaign");
        require(amount > 0 && amount <= address(this).balance, "Invalid amount");

        uint256 reqId = nextWithdrawalId++;
        withdrawals[reqId] = WithdrawalRequest({
            id: reqId,
            campaignId: campaignId,
            charity: msg.sender,
            amount: amount,
            approved: false,
            executed: false
        });
        emit WithdrawalRequested(reqId, campaignId, msg.sender, amount);
    }

    function approveWithdrawal(uint256 requestId) external onlyOwner {
        WithdrawalRequest storage wr = withdrawals[requestId];
        require(!wr.approved, "Already approved");
        require(!wr.executed, "Already executed");
        wr.approved = true;
        emit WithdrawalApproved(requestId);
    }

    function executeWithdrawal(uint256 requestId) external nonReentrant {
        WithdrawalRequest storage wr = withdrawals[requestId];
        require(msg.sender == wr.charity, "Only charity");
        require(wr.approved, "Not approved");
        require(!wr.executed, "Already executed");
        require(wr.amount <= address(this).balance, "Insufficient contract balance");

        wr.executed = true;
        address payout = charities[wr.charity].payout;
        (bool ok, ) = payout.call{value: wr.amount}("");
        require(ok, "Transfer failed");
        emit WithdrawalExecuted(requestId, payout, wr.amount);
    }

    // ------- Helpers -------
    function contractBalance() external view returns (uint256) {
        return address(this).balance;
    }
}
