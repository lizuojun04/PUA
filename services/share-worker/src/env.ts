import type { RateLimiter } from './limits';

export interface Env {
  WORKSHOP_UPLOAD_ENABLED?: string;
  WORKSHOP_AUTO_APPROVE?: string;
  WORKSHOP_GITHUB_CLIENT_ID?: string;
  WORKSHOP_GITHUB_API_URL?: string;
  MARKET_SOURCE_URL?: string;
  PET_MARKET_ENABLED?: string;
  ASSETS: { fetch(request: Request): Promise<Response> };
  BUCKET: R2Bucket;
  DL: R2Bucket;
  QUOTA?: KVNamespace;
  UPLOAD_BURST?: RateLimiter;
  READ_LIMIT?: RateLimiter;
  ADMIN_KEY?: string;
  UPLOADS_PER_HOUR?: string;
  MAX_BYTES?: string;
  BETA_GUARD?: DurableObjectNamespace;
  BETA_SECRET?: string;
  DOWNLOAD_ACCESS?: string;
  CN_BASE_URL?: string;
  DL_BASE_URL?: string;
  DOWNLOADS?: AnalyticsEngineDataset;
  CHECKS?: AnalyticsEngineDataset;
  USAGE?: AnalyticsEngineDataset;
  USAGE_V4?: AnalyticsEngineDataset;
  STATS_SALT?: DurableObjectNamespace;
  WHALE_ISLAND_REGISTRY?: DurableObjectNamespace;
  USAGE_SECRET?: string;
  USAGE_LIMIT?: RateLimiter;
  MARKET_STATS?: DurableObjectNamespace;
  MARKET_STATS_LIMIT?: RateLimiter;
  GITHUB_TOKEN?: string;
}
