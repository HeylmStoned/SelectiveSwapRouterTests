require("@nomicfoundation/hardhat-toolbox");
require("dotenv").config();

/** @type import('hardhat/config').HardhatUserConfig */
module.exports = {
  solidity: {
    compilers: [
      {
        version: "0.7.6",
        settings: {
          evmVersion: "istanbul",
          optimizer: {
            enabled: true,
            runs: 800
          },
          metadata: {
            bytecodeHash: "none"
          }
        }
      }
    ],
    overrides: {
      "@uniswap/v3-core/contracts/libraries/TickMath.sol": {
        version: "0.7.6",
        settings: {
          optimizer: {
            enabled: true,
            runs: 1000000
          }
        }
      }
    }
  },
  networks: {
    megaethTestnet: {
      url: "https://timothy.megaeth.com/rpc",
      chainId: 6343,
      accounts: process.env.PRIVATE_KEY ? [process.env.PRIVATE_KEY] : [],
      timeout: 300000,
    },
  }
};
