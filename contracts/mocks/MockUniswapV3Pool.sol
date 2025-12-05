// SPDX-License-Identifier: MIT
pragma solidity =0.7.6;

import '@openzeppelin/contracts/token/ERC20/IERC20.sol';
import '@uniswap/v3-core/contracts/interfaces/callback/IUniswapV3SwapCallback.sol';

/// @notice Mock Uniswap V3 Pool for testing SelectiveTaxRouter
contract MockUniswapV3Pool {
    address public immutable token0;
    address public immutable token1;
    uint24 public immutable fee;

    // Simulated exchange rate: 1:1 for simplicity
    uint256 public exchangeRate = 1e18;

    constructor(address _token0, address _token1, uint24 _fee) {
        // Ensure token0 < token1 (Uniswap convention)
        require(_token0 < _token1, "token0 must be < token1");
        token0 = _token0;
        token1 = _token1;
        fee = _fee;
    }

    /// @notice Mock swap function that simulates Uniswap V3 behavior
    function swap(
        address recipient,
        bool zeroForOne,
        int256 amountSpecified,
        uint160 /* sqrtPriceLimitX96 */,
        bytes calldata data
    ) external returns (int256 amount0, int256 amount1) {
        bool exactInput = amountSpecified > 0;
        
        if (exactInput) {
            // Exact input swap
            uint256 amountIn = uint256(amountSpecified);
            uint256 amountOut = amountIn; // 1:1 rate for testing
            
            if (zeroForOne) {
                // Swapping token0 -> token1
                amount0 = int256(amountIn);
                amount1 = -int256(amountOut);
                
                // Callback to get tokens from router
                IUniswapV3SwapCallback(msg.sender).uniswapV3SwapCallback(
                    amount0, amount1, data
                );
                
                // Send output tokens to recipient
                IERC20(token1).transfer(recipient, amountOut);
            } else {
                // Swapping token1 -> token0
                amount0 = -int256(amountOut);
                amount1 = int256(amountIn);
                
                IUniswapV3SwapCallback(msg.sender).uniswapV3SwapCallback(
                    amount0, amount1, data
                );
                
                IERC20(token0).transfer(recipient, amountOut);
            }
        } else {
            // Exact output swap
            uint256 amountOut = uint256(-amountSpecified);
            uint256 amountIn = amountOut; // 1:1 rate for testing
            
            if (zeroForOne) {
                // Swapping token0 -> token1, want exact token1 out
                amount0 = int256(amountIn);
                amount1 = -int256(amountOut);
                
                IUniswapV3SwapCallback(msg.sender).uniswapV3SwapCallback(
                    amount0, amount1, data
                );
                
                IERC20(token1).transfer(recipient, amountOut);
            } else {
                // Swapping token1 -> token0, want exact token0 out
                amount0 = -int256(amountOut);
                amount1 = int256(amountIn);
                
                IUniswapV3SwapCallback(msg.sender).uniswapV3SwapCallback(
                    amount0, amount1, data
                );
                
                IERC20(token0).transfer(recipient, amountOut);
            }
        }
    }

    /// @notice Fund the pool with tokens for testing
    function fund(address token, uint256 amount) external {
        IERC20(token).transferFrom(msg.sender, address(this), amount);
    }
}
