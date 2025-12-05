# SelectiveTaxRouter - Test Suite

Test suite for the SelectiveTaxRouter contract - a Uniswap V3 router with per-token tax collection.

## Setup

```bash
npm install
```

## Run Tests

```bash
# Run all tests
npm test

# Run unit tests only
npm run test:local

# Run swap validation tests only
npm run test:swap
```

## Test Coverage

### Unit Tests (`test/SelectiveTaxRouter.local.test.js`) - 23 tests
- **Deployment** - Factory, owner, initial state
- **Tax Configuration** - Single token, batch, validation, events
- **Tax Exemption** - Set exemption, events, access control
- **View Functions** - willBeTaxed, calculateTax
- **Pausability** - Pause, unpause, access control
- **Emergency Withdraw** - When paused, access control

### Swap Validation Tests (`test/SelectiveTaxRouter.swap.test.js`) - 6 tests
- **exactInputSingle** - Pause, deadline, recipient, same token
- **exactOutputSingle** - Pause, deadline

## Testnet Deployment Script

`scripts/deploy-and-test-router.js` - Deploys and verifies tax collection on MegaETH testnet.

### Setup
1. Copy `.env.example` to `.env`
2. Add your private key to `.env`

### Run
```bash
npx hardhat run scripts/deploy-and-test-router.js --network megaethTestnet
```

### Uniswap V3 Deployment (MegaETH Testnet)
- Factory: `0x94996d371622304f2eb85df1eb7f328f7b317c3e`
- QuoterV2: `0xcee153bd81db8a2d6f93fcceb4a9af26fc36ce49`

## Contract

The main contract `SelectiveTaxRouter.sol` implements:
- Per-token tax configuration (0-25%)
- Tax exemption system
- Pausability for emergencies
- Emergency token withdrawal

## Author

@alex_devs_
