import { core } from '../services/core.js';

// AI and Mongo transports stay in the host. No healthy fallback on a bad score.
export const reconcileHealth = (result) => core('analysis', result);
