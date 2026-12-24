import "reflect-metadata";
import { NestFactory } from "@nestjs/core";
import { AppModule } from "./app.module.js";

const HOST = process.env.SPROUT_HOST || process.env.HOST || "127.0.0.1";
const PORT = Number(process.env.SPROUT_PORT ?? process.env.PORT ?? 8787);
if (!Number.isInteger(PORT) || PORT < 0 || PORT > 65535) throw new Error("invalid port");

async function bootstrap() {
  const app = await NestFactory.create(AppModule, {
    bodyParser: false,
    logger: ["error", "warn"],
  });
  app.enableShutdownHooks();
  await app.listen(PORT, HOST);
  const address = app.getHttpServer().address();
  const port = typeof address === "object" && address ? address.port : PORT;
  console.log(`Sprout sync service listening on http://${HOST}:${port}`);
}

void bootstrap();
