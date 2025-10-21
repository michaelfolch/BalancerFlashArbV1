// SPDX-License-Identifier: MIT
pragma solidity ^0.8.17;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IVault} from "./interfaces/IBalancer/IVault.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IPermit2} from "./interfaces/IPermit2/IPermit2.sol";

contract BalancerFlashArb is Ownable {
    IVault public immutable VAULT;
    IPermit2 public constant PERMIT2 = IPermit2(0x000000000022D473030F116dDEE9F6B43aC78BA3);

    // Common tokens
    address constant WETH = 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1;
    address constant USDC = 0xFF970A61A04b1cA14834A43f5dE4533eBDDB5CC8;
    
    event ArbExecuted(uint256 borrowed, uint256 profit);
    
    constructor(IVault _vault) Ownable(msg.sender) {
        VAULT = _vault;

        IERC20(USDC).approve(address(PERMIT2), type(uint256).max);
        IERC20(WETH).approve(address(PERMIT2), type(uint256).max);
    }

    struct SwapParams {
        bytes data;
        address settler;
    }

    function executeArb(
        address token,
        uint256 amount,
        SwapParams calldata swap1,
        SwapParams calldata swap2,
        uint256 minProfit
    ) external onlyOwner {

        // Then approve the 0x protocol via Permit2
        PERMIT2.approve(
            USDC,
            swap1.settler,
            type(uint160).max,
            type(uint48).max
        );
        
        PERMIT2.approve(
            WETH,
            swap2.settler,
            type(uint160).max,
            type(uint48).max
        );

        VAULT.unlock(
            abi.encode(token, amount, swap1, swap2, minProfit)
        );
    }

    function approveTokens() external onlyOwner {
        IERC20(USDC).approve(
            address(PERMIT2),
            type(uint256).max
        );
        IERC20(WETH).approve(
            address(PERMIT2),
            type(uint256).max
        );
    }

    function onVaultCallback(bytes memory data) external returns (bytes memory) {
        require(msg.sender == address(VAULT), "!vault");
        
        (
            address token,
            uint256 amount,
            SwapParams memory swap1,
            SwapParams memory swap2,
            uint256 minProfit
        ) = abi.decode(data, (address, uint256, SwapParams, SwapParams, uint256));
        
        _executeSwap(token, amount, swap1, swap2, minProfit);
        return "";
    }

    function _executeSwap(
        address token,
        uint256 amount,
        SwapParams memory swap1,
        SwapParams memory swap2,
        uint256 minProfit
    ) internal {
        // First swap
        IERC20(token).approve(swap1.settler, amount);
        (bool ok1,) = swap1.settler.call(swap1.data);
        require(ok1, "swap1 failed");
        
        // Second swap
        address weth = 0x82aF49447D8a07e3bd95BD0d56f35241523fBab1;
        uint256 wethBal = IERC20(weth).balanceOf(address(this));
        IERC20(weth).approve(swap2.settler, wethBal);
        
        (bool ok2,) = swap2.settler.call(swap2.data);
        require(ok2, "swap2 failed");
        
        // Verify profit and settle
        uint256 endBal = IERC20(token).balanceOf(address(this));
        require(endBal >= amount + minProfit, "!profit");
        
        IERC20(token).approve(address(VAULT), amount);
        VAULT.settle(IERC20(token), amount);
        
        emit ArbExecuted(amount, endBal - amount);
    }

    function rescueTokens(address token) external onlyOwner {
        IERC20(token).transfer(
            owner(),
            IERC20(token).balanceOf(address(this))
        );
    }
}