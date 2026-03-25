/**
 * StargatePay Server SDK
 *
 * TypeScript SDK for server-side StargatePay payment integration.
 * This SDK handles API authentication securely - never expose credentials to the frontend!
 *
 * @example
 * ```typescript
 * import { StargatePayClient } from 'stargatepay-sdk-server'
 *
 * const client = new StargatePayClient({
 *   baseUrl: 'https://api.stargatepay.io',
 *   apiKey: process.env.STARGATEPAY_API_KEY!,
 *   apiSecret: process.env.STARGATEPAY_API_SECRET!,
 * })
 *
 * // Create an order
 * const order = await client.createOrder({
 *   dappOrderId: 'my-order-123',
 *   chainId: 97,
 *   tokenSymbol: 'USDC',
 *   tokenContract: '0x...',
 *   fromAddress: userWalletAddress,
 *   amountWei: '1000000',
 * })
 *
 * // Return order to frontend for payment
 * res.json(order)
 * ```
 */

export { StargatePayClient } from './client.js'
export { calculateSignature, signRequest } from './signature.js'

// stargatepay helper functions
export { toCAIP2, fromCAIP2, parseStargatePayHeader } from './types.js'

export type {
  StargatePayConfig,
  CreateOrderParams,
  Order,
  OrderProof,
  OrderProofResponse,
  OrderStatus,
  PaymentFlow,
  MerchantInfo,
  MerchantToken,
  CalldataSignRequest,
  EIP712Domain,
  EIP712Type,
  StargatePayError,
  // stargatepay types
  StargatePayPaymentRequired,
  StargatePayPaymentOption,
  StargatePayResource,
  StargatePayExtension,
} from './types.js'
