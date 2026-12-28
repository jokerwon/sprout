/// <reference types="node" />
import { defineConfig } from "prisma/config";

export default defineConfig({
  schema: "prisma/schema.prisma",
  datasource: {
    url: process.env.DATABASE_URL ?? process.env.SPROUT_DATABASE_URL ?? "postgresql://localhost/sprout",
  },
});
