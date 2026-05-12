// SPDX-License-Identifier: MIT
pragma solidity ^0.8.26;

import {Test} from "forge-std/Test.sol";
import {PoolManager} from "v4-core/PoolManager.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {PendleLPHook} from "../../src/PendleLPHook.sol";

/// @dev Minimal ERC-20 mock with public mint
contract MockERC20 {
    string  public name;
    string  public symbol;
    uint8   public decimals = 18;
    uint256 public totalSupply;

    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    constructor(string memory _name, string memory _symbol) {
        name   = _name;
        symbol = _symbol;
    }

    function mint(address to, uint256 amount) external {
        totalSupply        += amount;
        balanceOf[to]      += amount;
        emit Transfer(address(0), to, amount);
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        emit Approval(msg.sender, spender, amount);
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(balanceOf[msg.sender] >= amount, "ERC20: insufficient balance");
        balanceOf[msg.sender] -= amount;
        balanceOf[to]         += amount;
        emit Transfer(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        require(balanceOf[from] >= amount, "ERC20: insufficient balance");
        require(allowance[from][msg.sender] >= amount, "ERC20: insufficient allowance");
        allowance[from][msg.sender] -= amount;
        balanceOf[from]            -= amount;
        balanceOf[to]              += amount;
        emit Transfer(from, to, amount);
        return true;
    }
}

abstract contract HookTestBase is Test {
    // ── Constants ─────────────────────────────────────────────────────────────
    uint256 constant MATURITY   = 1_800_000_000;
    int24   constant TICK_LOWER = -600;
    int24   constant TICK_UPPER =  600;

    uint160 constant HOOK_FLAGS = uint160(
        Hooks.BEFORE_INITIALIZE_FLAG    |
        Hooks.AFTER_INITIALIZE_FLAG     |
        Hooks.BEFORE_ADD_LIQUIDITY_FLAG |
        Hooks.BEFORE_REMOVE_LIQUIDITY_FLAG |
        Hooks.AFTER_SWAP_FLAG
    );

    // ── State ─────────────────────────────────────────────────────────────────
    PoolManager   public poolManager;
    MockERC20     public tokenA;
    MockERC20     public tokenB;
    PendleLPHook  public hook;
    PoolKey       public poolKey;

    function setUp() public virtual {
        // Deploy PoolManager (constructor takes address initialOwner)
        poolManager = new PoolManager(address(this));

        // Deploy two tokens and sort them so lower address = currency0
        tokenA = new MockERC20("Token A", "TKA");
        tokenB = new MockERC20("Token B", "TKB");

        // Sort: currency0 < currency1 by address
        address addr0;
        address addr1;
        if (address(tokenA) < address(tokenB)) {
            addr0 = address(tokenA);
            addr1 = address(tokenB);
        } else {
            addr0 = address(tokenB);
            addr1 = address(tokenA);
        }

        address hookAddr = address(uint160(HOOK_FLAGS));

        // The accountingAsset is token1 (addr1)
        deployCodeTo(
            "PendleLPHook.sol:PendleLPHook",
            abi.encode(
                address(poolManager),
                MATURITY,
                TICK_LOWER,
                TICK_UPPER,
                addr1
            ),
            hookAddr
        );
        hook = PendleLPHook(hookAddr);

        poolKey = PoolKey({
            currency0:   Currency.wrap(addr0),
            currency1:   Currency.wrap(addr1),
            fee:         3000,
            tickSpacing: 60,
            hooks:       IHooks(hookAddr)
        });
    }
}
