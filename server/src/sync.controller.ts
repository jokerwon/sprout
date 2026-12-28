import { All, Controller, Get, HttpException, HttpStatus, Req, Res } from "@nestjs/common";
import type { IncomingMessage, ServerResponse } from "node:http";
import { handleRequest, healthCheck } from "./service.mjs";

@Controller()
export class SyncController {
  @Get("health")
  async health() {
    try {
      return await healthCheck();
    } catch (error) {
      throw new HttpException({ status: "unhealthy" }, HttpStatus.SERVICE_UNAVAILABLE, { cause: error });
    }
  }

  @All()
  async handle(@Req() req: IncomingMessage, @Res() res: ServerResponse) {
    await handleRequest(req, res);
  }
}
