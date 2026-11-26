import { bindings, defineConfig, exports } from 'cf/config';
import * as entrypoint from './src/index.ts' with { type: 'cf-worker' };
export default defineConfig({ worker: {
 name: 'payscope-push', compatibilityDate: '2026-11-07', entrypoint, workersDev: true, compatibilityFlags: ['nodejs_compat'],
 exports: { RegistrationGate: exports.durableObject({storage: 'sqlite'}), DeviceSchedule: exports.durableObject({storage: 'sqlite'}) },
 observability: { enabled: true, logs: {enabled: true}, traces: {enabled: true, headSamplingRate: 0.01} },
 env: { APNS_KEY: bindings.secret(), APNS_KEY_ID: bindings.secret(), APNS_TEAM_ID: bindings.secret(), BUNDLE_ID: bindings.text('DyonisosFergadiotis.PayScope') }
} });
