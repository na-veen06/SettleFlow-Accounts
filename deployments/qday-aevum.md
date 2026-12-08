# SettleFlow Smart Account - QDay Aevum

## Network

- Network: QDay Aevum Testnet
- Chain ID: 44005
- RPC: https://rpc-test.qday.info
- Bundler: https://bundler.qday.info
- EntryPoint version: ERC-4337 v0.7

## Contract Addresses

- EntryPoint: 0x0000000071727De22E5E9d8BAf0edAc6f37da032
- Smart Account: 0xadbb94e0EAE68B3Ee7282025903adE0FcF4c19Ce
- Owner: 0x04d2DAa83A8C85153d5c7D001f678d220cBB9B07

## Deployment

- Block: 5204815
- Gas used: 586928
- Transaction:
  0xd6d02ec592d0ee54686672585a7493cd4479a61eebed424f1aa0e726e55cad98

## First Successful UserOperation

- UserOperation hash:
  0x19cc8b483446b4565472b7fb24d541e665bc93502cd070afae6d1e76ec200ebb
- Transaction:
  0x66b2a9e385d2d649d472dfedc4e2692688ea371bcd9915c94e5fd80f7bdea465
- Block: 5206717
- Success: true
- UserOperation gas used: 129346
- Transaction gas used: 118256
- Transfer amount: 0.001 tQDAY

## Verification

- 18 unit tests passed.
- 4 EntryPoint integration tests passed.
- Bundler gas estimation successful.
- Bundler UserOperation acceptance successful.
- Direct EntryPoint execution successful.
- Bundler receipt indexing successful.

## Known Limitations

- Automatic bundler inclusion remains unresolved.
- First UserOperation was executed through direct EntryPoint submission.
- Current account supports owner authorization only.
- Contract has not been independently audited.
- Restricted session keys will require a new deployment.

## Successful Automatic Bundler Inclusion

- UserOperation hash:
  0x0857cd5a110e97865d979f5acaa22275dfa95fcbf852c29639c78db67675f58e
- Transaction:
  0x31e016bd319c9d081051053a2aed1ae8a6e4975a37cdc28ee3cc360b48c85844
- Transaction sender:
  0x564672599a03d22ab05eecc83c3591db0e86246a
- Nonce: 1
- Account nonce after execution: 2
- Success: true
- Status: mined
- Manual EntryPoint submission: No

### Successful Gas Configuration

- Call gas limit: 20000
- Verification gas limit: 90000
- Pre-verification gas: 55000
- Max priority fee: 2 gwei
- Max fee: 3 gwei

### Resolution

Automatic bundler inclusion was successfully demonstrated
after replacing the pending UserOperation with higher fees.

The exact minimum bundler fee policy remains unverified.
