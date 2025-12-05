// SPDX-License-Identifier: MIT
pragma solidity =0.7.6;
pragma abicoder v2;

import '@uniswap/v3-core/contracts/interfaces/IUniswapV3Pool.sol';
import '@uniswap/v3-core/contracts/interfaces/callback/IUniswapV3SwapCallback.sol';
import '@uniswap/v3-core/contracts/libraries/TickMath.sol';
import '@uniswap/v3-periphery/contracts/libraries/Path.sol';
import '@openzeppelin/contracts/token/ERC20/IERC20.sol';
import '@openzeppelin/contracts/token/ERC20/SafeERC20.sol';
import '@openzeppelin/contracts/access/Ownable.sol';
import '@openzeppelin/contracts/utils/Pausable.sol';

/**
 * @title SelectiveTaxRouter
 * @author @alex_devs_
 * @notice Swap router with configurable per-token tax on Uniswap V3
 * 
 * Features:
 * - Only configured tokens are taxed 
 * - All other tokens trade normally (0% tax)
 * - 10% of taxable token swaps go to vault
 * - Works with existing Uniswap V3 pools
 * - No core contract modifications needed
 */
contract SelectiveTaxRouter is IUniswapV3SwapCallback, Ownable, Pausable {
    using Path for bytes;
    using SafeERC20 for IERC20;

    address public immutable factory;
    
    // Reentrancy protection
    uint256 private constant _NOT_ENTERED = 1;
    uint256 private constant _ENTERED = 2;
    uint256 private _status;
    
    /// @notice Maximum allowed tax rate in basis points (2500 = 25%)
    uint256 public constant MAX_TAX_PERCENTAGE = 2500;
    
    /// @notice Default tax rate in basis points (1000 = 10%)
    uint256 public constant DEFAULT_TAX_PERCENTAGE = 1000;
    
    /// @notice Per-token tax configuration
    /// @param isTaxable Whether this token is subject to tax
    /// @param vault Address receiving tax payments for this token
    /// @param taxRate Tax rate in basis points (e.g., 1000 = 10%)
    struct TokenTaxConfig {
        bool isTaxable;
        address vault;
        uint256 taxRate;
    }
    
    /// @notice Mapping of token address to its tax configuration
    mapping(address => TokenTaxConfig) public tokenTaxConfig;
    
    /// @notice Addresses exempt from paying tax (e.g., team wallets, vaults)
    mapping(address => bool) public isTaxExempt;
    
    /// @notice Emitted when tax is collected from a swap
    /// @param token The token being taxed
    /// @param payer The address paying the tax
    /// @param vault The vault receiving the tax
    /// @param amount The amount of tax collected
    event TaxCollected(address indexed token, address indexed payer, address indexed vault, uint256 amount);
    
    /// @notice Emitted when a token's tax configuration changes
    /// @param token The token being configured
    /// @param taxable Whether the token is now taxable
    /// @param vault The vault address for this token
    /// @param taxRate The tax rate in basis points
    event TokenTaxConfigured(address indexed token, bool taxable, address vault, uint256 taxRate);
    
    /// @notice Emitted when an address's tax exemption status changes
    /// @param account The address whose exemption status changed
    /// @param exempt Whether the address is now exempt
    event TaxExemptionUpdated(address indexed account, bool exempt);
    
    /// @notice Data passed to swap callback
    /// @param path Encoded path of the swap
    /// @param payer Address that will pay for the swap
    struct SwapCallbackData {
        bytes path;
        address payer;
    }
    
    /// @notice Construct a SelectiveTaxRouter
    /// @param _factory The Uniswap V3 factory address
    constructor(address _factory) {
        require(_factory != address(0), 'Factory cannot be zero');
        factory = _factory;
        _status = _NOT_ENTERED;
    }
    
    /**
     * @dev Prevents a contract from calling itself, directly or indirectly.
     * Calling a `nonReentrant` function from another `nonReentrant`
     * function is not supported.
     */
    modifier nonReentrant() {
        require(_status != _ENTERED, "ReentrancyGuard: reentrant call");
        _status = _ENTERED;
        _;
        _status = _NOT_ENTERED;
    }
    
    // ==================== TAX CONFIGURATION ====================
    
    /**
     * @notice Configure tax for a specific token with its own vault
     * @param token The token address to configure
     * @param taxable Whether token should be taxed
     * @param vault The vault address to receive tax (required if taxable=true)
     * @param taxRate Tax rate in basis points (e.g., 1000 = 10%, max 2500 = 25%)
     */
    function setTokenTaxConfig(
        address token, 
        bool taxable, 
        address vault,
        uint256 taxRate
    ) external onlyOwner {
        require(token != address(0), "Token cannot be zero");
        if (taxable) {
            require(vault != address(0), "Vault cannot be zero for taxable token");
            require(vault != address(this), "Vault cannot be router");
            require(taxRate > 0 && taxRate <= MAX_TAX_PERCENTAGE, "Tax rate must be 0 < rate <= MAX");
        }
        
        tokenTaxConfig[token] = TokenTaxConfig({
            isTaxable: taxable,
            vault: vault,
            taxRate: taxable ? taxRate : 0
        });
        
        // Exempt the vault from tax
        if (taxable) {
            isTaxExempt[vault] = true;
        }
        
        emit TokenTaxConfigured(token, taxable, vault, taxable ? taxRate : 0);
    }
    
    /**
     * @notice Batch configure multiple tokens (all with same vault and rate)
     * @dev Useful for configuring multiple tokens quickly
     * @param tokens Array of token addresses to configure
     * @param taxable Whether these tokens should be taxed
     * @param vault The vault address to receive tax (required if taxable=true)
     * @param taxRate Tax rate in basis points (e.g., 1000 = 10%, max 2500 = 25%)
     */
    function setTokenTaxConfigBatch(
        address[] calldata tokens,
        bool taxable,
        address vault,
        uint256 taxRate
    ) external onlyOwner {
        require(tokens.length > 0, "Empty tokens array");
        if (taxable) {
            require(vault != address(0), "Vault cannot be zero for taxable tokens");
            require(vault != address(this), "Vault cannot be router");
            require(taxRate > 0 && taxRate <= MAX_TAX_PERCENTAGE, "Tax rate must be 0 < rate <= MAX");
        }
        
        for (uint256 i = 0; i < tokens.length; i++) {
            require(tokens[i] != address(0), "Token cannot be zero");
            tokenTaxConfig[tokens[i]] = TokenTaxConfig({
                isTaxable: taxable,
                vault: vault,
                taxRate: taxable ? taxRate : 0
            });
            emit TokenTaxConfigured(tokens[i], taxable, vault, taxable ? taxRate : 0);
        }
        
        // Exempt the vault from tax
        if (taxable) {
            isTaxExempt[vault] = true;
        }
    }
    
    /**
     * @notice Set tax exemption for address (e.g., team wallets)
     * @param account The address to update exemption for
     * @param exempt Whether the address should be exempt from tax
     */
    function setTaxExempt(address account, bool exempt) external onlyOwner {
        require(account != address(0), 'Account cannot be zero');
        isTaxExempt[account] = exempt;
        emit TaxExemptionUpdated(account, exempt);
    }
    
    // ==================== EMERGENCY ====================
    
    /**
     * @notice Pause all swaps in case of emergency
     * @dev Only owner can pause. Use in case of discovered vulnerability.
     */
    function pause() external onlyOwner {
        _pause();
    }
    
    /**
     * @notice Unpause swaps after emergency is resolved
     * @dev Only owner can unpause.
     */
    function unpause() external onlyOwner {
        _unpause();
    }
    
    /**
     * @notice Emergency withdraw tokens stuck in contract
     * @dev Only callable when paused to prevent abuse
     * @param token Token address to withdraw
     * @param to Recipient address
     * @param amount Amount to withdraw
     */
    function emergencyWithdraw(address token, address to, uint256 amount) external onlyOwner whenPaused {
        require(to != address(0), 'Invalid recipient');
        IERC20(token).safeTransfer(to, amount);
    }
    
    // ==================== SWAP FUNCTIONS ====================
    
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 deadline;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }
    
    /**
     * @notice Swap exact input tokens for output tokens (single pool)
     * @dev Applies 10% tax if tokenIn is taxable. Tax is deducted from amountIn before swap.
     * @param params The swap parameters
     * @return amountOut The amount of output tokens received
     */
    function exactInputSingle(ExactInputSingleParams calldata params)
        external
        payable
        nonReentrant
        whenNotPaused
        returns (uint256 amountOut)
    {
        require(block.timestamp <= params.deadline, 'Transaction too old');
        require(params.tokenIn != address(0) && params.tokenOut != address(0), 'Invalid tokens');
        require(params.tokenIn != params.tokenOut, 'Tokens must differ');
        require(params.recipient != address(0) && params.amountIn > 0, 'Invalid params');
        
        TokenTaxConfig memory config = tokenTaxConfig[params.tokenIn];
        
        // Calculate and collect tax
        if (config.isTaxable && !isTaxExempt[msg.sender]) {
            uint256 taxAmount = (params.amountIn * config.taxRate) / 10000;
            IERC20(params.tokenIn).safeTransferFrom(msg.sender, config.vault, taxAmount);
            emit TaxCollected(params.tokenIn, msg.sender, config.vault, taxAmount);
            
            // Swap with remaining amount
            (int256 amount0, int256 amount1) = getPool(params.tokenIn, params.tokenOut, params.fee).swap(
                params.recipient,
                params.tokenIn < params.tokenOut,
                int256(params.amountIn - taxAmount),
                params.sqrtPriceLimitX96 == 0
                    ? (params.tokenIn < params.tokenOut ? TickMath.MIN_SQRT_RATIO + 1 : TickMath.MAX_SQRT_RATIO - 1)
                    : params.sqrtPriceLimitX96,
                encodeCallbackData(params.tokenIn, params.fee, params.tokenOut, msg.sender)
            );
            amountOut = uint256(-(params.tokenIn < params.tokenOut ? amount1 : amount0));
        } else {
            // No tax - swap full amount
            (int256 amount0, int256 amount1) = getPool(params.tokenIn, params.tokenOut, params.fee).swap(
                params.recipient,
                params.tokenIn < params.tokenOut,
                int256(params.amountIn),
                params.sqrtPriceLimitX96 == 0
                    ? (params.tokenIn < params.tokenOut ? TickMath.MIN_SQRT_RATIO + 1 : TickMath.MAX_SQRT_RATIO - 1)
                    : params.sqrtPriceLimitX96,
                encodeCallbackData(params.tokenIn, params.fee, params.tokenOut, msg.sender)
            );
            amountOut = uint256(-(params.tokenIn < params.tokenOut ? amount1 : amount0));
        }
        
        require(amountOut >= params.amountOutMinimum, 'Too little received');
    }
    
    struct ExactOutputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 deadline;
        uint256 amountOut;
        uint256 amountInMaximum;
        uint160 sqrtPriceLimitX96;
    }
    
    /**
     * @notice Swap input tokens for exact output amount (single pool)
     * @dev Tax is added ON TOP of required amountIn. User pays swap amount + 10% tax.
     * @param params The swap parameters
     * @return amountIn The amount of input tokens required (excluding tax)
     */
    function exactOutputSingle(ExactOutputSingleParams calldata params)
        external
        payable
        nonReentrant
        whenNotPaused
        returns (uint256 amountIn)
    {
        require(block.timestamp <= params.deadline, 'Transaction too old');
        require(params.tokenIn != address(0) && params.tokenOut != address(0), 'Invalid tokens');
        require(params.tokenIn != params.tokenOut, 'Tokens must differ');
        require(params.recipient != address(0) && params.amountOut > 0, 'Invalid params');
        
        TokenTaxConfig memory config = tokenTaxConfig[params.tokenIn];
        
        // Execute swap to get exact output
        (int256 amount0Delta, int256 amount1Delta) = getPool(params.tokenIn, params.tokenOut, params.fee).swap(
            params.recipient,
            params.tokenIn < params.tokenOut,
            -int256(params.amountOut),
            params.sqrtPriceLimitX96 == 0
                ? (params.tokenIn < params.tokenOut ? TickMath.MIN_SQRT_RATIO + 1 : TickMath.MAX_SQRT_RATIO - 1)
                : params.sqrtPriceLimitX96,
            encodeCallbackData(params.tokenOut, params.fee, params.tokenIn, msg.sender)
        );
        
        // Get required input amount
        amountIn = params.tokenIn < params.tokenOut ? uint256(amount0Delta) : uint256(amount1Delta);
        require(uint256(-(params.tokenIn < params.tokenOut ? amount1Delta : amount0Delta)) == params.amountOut, 'Output mismatch');
        
        // Calculate and collect tax (added on top)
        if (config.isTaxable && !isTaxExempt[msg.sender]) {
            uint256 taxAmount = (amountIn * config.taxRate) / 10000;
            require(amountIn + taxAmount <= params.amountInMaximum, 'Too much requested');
            IERC20(params.tokenIn).safeTransferFrom(msg.sender, config.vault, taxAmount);
            emit TaxCollected(params.tokenIn, msg.sender, config.vault, taxAmount);
        } else {
            require(amountIn <= params.amountInMaximum, 'Too much requested');
        }
    }
    
    // ==================== CALLBACK ====================
    
    /// @inheritdoc IUniswapV3SwapCallback
    function uniswapV3SwapCallback(
        int256 amount0Delta,
        int256 amount1Delta,
        bytes calldata _data
    ) external override {
        require(amount0Delta > 0 || amount1Delta > 0, 'Invalid amounts');
        
        // Decode simplified callback data
        (bytes memory path, address payer) = abi.decode(_data, (bytes, address));
        (address tokenIn, address tokenOut, uint24 fee) = path.decodeFirstPool();
        
        // Verify callback is from legitimate pool (inline validation)
        address expectedPool = address(getPool(tokenIn, tokenOut, fee));
        require(msg.sender == expectedPool, 'Invalid callback');
        
        // Pay the pool
        uint256 amountToPay = amount0Delta > 0 ? uint256(amount0Delta) : uint256(amount1Delta);
        
        if (payer == address(this)) {
            // Internal transfer
            IERC20(tokenIn).safeTransfer(msg.sender, amountToPay);
        } else {
            // Transfer from user
            IERC20(tokenIn).safeTransferFrom(payer, msg.sender, amountToPay);
        }
    }
    
    // ==================== INTERNAL ====================
    
    /// @notice Encode callback data for swap
    function encodeCallbackData(address tokenIn, uint24 fee, address tokenOut, address payer) 
        private 
        pure 
        returns (bytes memory) 
    {
        return abi.encode(abi.encodePacked(tokenIn, fee, tokenOut), payer);
    }
    
    /// @notice Get the Uniswap V3 pool for a token pair and fee tier
    /// @dev Reverts if pool does not exist
    /// @param tokenA First token address
    /// @param tokenB Second token address
    /// @param fee Fee tier in hundredths of a bip
    /// @return pool The Uniswap V3 pool instance
    function getPool(
        address tokenA,
        address tokenB,
        uint24 fee
    ) private view returns (IUniswapV3Pool pool) {
        // Inline pool address computation to avoid library issues
        require(tokenA != tokenB);
        (address token0, address token1) = tokenA < tokenB ? (tokenA, tokenB) : (tokenB, tokenA);
        require(token0 != address(0));
        
        pool = IUniswapV3Pool(
            address(
                uint160(
                    uint256(
                        keccak256(
                            abi.encodePacked(
                                hex'ff',
                                factory,
                                keccak256(abi.encode(token0, token1, fee)),
                                hex'e34f199b19b2b4f47f68442619d555527d244f78a3297ea89325f843f87b8b54' // POOL_INIT_CODE_HASH
                            )
                        )
                    )
                )
            )
        );
    }
    
    // ==================== VIEW FUNCTIONS ====================
    
    /**
     * @notice Check if a specific swap would be taxed
     * @param tokenIn The input token address
     * @param user The user address making the swap
     * @return bool True if the swap would be taxed
     */
    function willBeTaxed(address tokenIn, address user) external view returns (bool) {
        return tokenTaxConfig[tokenIn].isTaxable && !isTaxExempt[user];
    }
    
    /**
     * @notice Calculate tax for a given swap amount
     * @param tokenIn The input token address
     * @param user The user address making the swap
     * @param amountIn The input amount before tax
     * @return taxAmount The amount of tax to be collected
     * @return swapAmount The amount that will be swapped (after tax deduction)
     * @return vault The vault address that will receive the tax
     */
    function calculateTax(address tokenIn, address user, uint256 amountIn) 
        external 
        view 
        returns (uint256 taxAmount, uint256 swapAmount, address vault) 
    {
        TokenTaxConfig memory config = tokenTaxConfig[tokenIn];
        if (config.isTaxable && !isTaxExempt[user]) {
            taxAmount = (amountIn * config.taxRate) / 10000;
            swapAmount = amountIn - taxAmount;
            vault = config.vault;
        } else {
            taxAmount = 0;
            swapAmount = amountIn;
            vault = address(0);
        }
    }
    
    /**
     * @notice Get tax configuration for a token
     * @param token The token address to query
     * @return isTaxable Whether the token is taxable
     * @return vault The vault address for this token's tax
     * @return taxRate The tax rate in basis points
     */
    function getTokenTaxConfig(address token) 
        external 
        view 
        returns (bool isTaxable, address vault, uint256 taxRate) 
    {
        TokenTaxConfig memory config = tokenTaxConfig[token];
        return (config.isTaxable, config.vault, config.taxRate);
    }
}
