import { All, Controller, Req, Res } from "@nestjs/common";
import type { IncomingMessage, ServerResponse } from "node:http";
// @ts-ignore -- plain ESM module keeps the sync action map and PostgreSQL persistence
import { handleRequest } from "../service.mjs";

@Controller()
export class SyncController {
  @All()
  async handle(@Req() req: IncomingMessage, @Res() res: ServerResponse) {
    await handleRequest(req, res);
  }
}
