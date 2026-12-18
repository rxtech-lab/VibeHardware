export interface User { sub: string; email: string }

export interface AuthEnv {
  SITE_URL: string;
  RXLAB_CLIENT_ID: string;
  RXLAB_CLIENT_SECRET: string;
  SESSION_SECRET: string;
}

export interface EmailEnv {
  SITE_URL: string;
  FLOWCY_URL?: string;
  FLOWCY_EMAIL_TOKEN?: string;
}

export interface StorageEnv extends EmailEnv {
  TURSO_DATABASE_URL: string;
  TURSO_AUTH_TOKEN: string;
  S3_ENDPOINT: string;
  S3_REGION: string;
  S3_BUCKET: string;
  S3_ACCESS_KEY_ID: string;
  S3_SECRET_ACCESS_KEY: string;
  UPLOAD_LIMIT: { limit(input: { key: string }): Promise<{ success: boolean }> };
}

export interface Env extends AuthEnv, StorageEnv {
  ASSETS?: { fetch(request: Request): Response | Promise<Response> };
}

export interface Context { waitUntil(promise: Promise<unknown>): void }

export interface QueryResult {
  type: string;
  error?: { message: string };
  response: { result: { rows: { value: string | null }[][] } };
}
