// SPDX-License-Identifier: MIT
pragma solidity =0.7.6;

import './MockUniswapV3Pool.sol';

/// @notice Mock factory that creates pools at deterministic CREATE2 addresses
/// @dev Deploys pools at addresses matching the router's CREATE2 computation
contract MockUniswapV3Factory {
    mapping(address => mapping(address => mapping(uint24 => address))) public getPool;
    
    /// @notice Pool init code hash - must match what router expects
    bytes32 public constant POOL_INIT_CODE_HASH = 
        0xe34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54;

    event PoolCreated(address token0, address token1, uint24 fee, address pool);

    /// @notice Compute the CREATE2 address for a pool (matches router logic)
    function computePoolAddress(
        address tokenA,
        address tokenB,
        uint24 fee
    ) public view returns (address) {
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        return address(
            uint160(
                uint256(
                    keccak256(
                        abi.encodePacked(
                            hex'ff',
                            address(this),
                            keccak256(abi.encode(token0, token1, fee)),
                            POOL_INIT_CODE_HASH
                        )
                    )
                )
            )
        );
    }

    /// @notice Create a pool using CREATE2 to match router's expected address
    function createPool(
        address tokenA,
        address tokenB,
        uint24 fee
    ) external returns (address pool) {
        require(tokenA != tokenB, "Same token");
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        require(token0 != address(0), "Zero address");
        require(getPool[token0][token1][fee] == address(0), "Pool exists");

        // Deploy using CREATE2 with the correct salt
        bytes32 salt = keccak256(abi.encode(token0, token1, fee));
        pool = address(new MockUniswapV3Pool{salt: salt}(token0, token1, fee));
        
        getPool[token0][token1][fee] = pool;
        getPool[token1][token0][fee] = pool;
        
        emit PoolCreated(token0, token1, fee, pool);
    }

    /// @notice Manually set a pool address (for testing with pre-computed addresses)
    function setPool(address tokenA, address tokenB, uint24 fee, address pool) external {
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        getPool[token0][token1][fee] = pool;
        getPool[token1][token0][fee] = pool;
    }
}
