import type { IncomingMessage, ServerResponse } from "node:http";

declare function configureDatabase(client: unknown): void;
declare function closeDatabase(): Promise<void>;
declare function initializeDatabase(client?: unknown): Promise<void>;
declare function handleRequest(req: IncomingMessage, res: ServerResponse): Promise<void>;
declare function healthCheck(): Promise<{ status: "ok" }>;
declare function dispatchAction(request: Record<string, unknown>): Promise<unknown>;

export { configureDatabase, closeDatabase, initializeDatabase, handleRequest, healthCheck, dispatchAction };
