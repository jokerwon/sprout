import { Module } from "@nestjs/common";
import { PrismaService } from "./prisma.service.js";
import { configureDatabase, initializeDatabase } from "./service.mjs";
import { SyncController } from "./sync.controller.js";

@Module({
  controllers: [SyncController],
  providers: [
    PrismaService,
    {
      provide: "DATABASE_READY",
      inject: [PrismaService],
      useFactory: async (prisma: PrismaService) => {
        configureDatabase(prisma);
        await initializeDatabase(prisma);
        return true;
      },
    },
  ],
  exports: [PrismaService],
})
export class AppModule {}
