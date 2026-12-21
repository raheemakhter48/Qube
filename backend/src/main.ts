import 'reflect-metadata';
import { Module } from '@nestjs/common';
import { NestFactory } from '@nestjs/core';
import { NestExpressApplication } from '@nestjs/platform-express';
import { Accounts } from './accounts.js';
import { Catalog } from './catalog.js';
import { ApiController } from './controller.js';
import { Database } from './database.js';
import { EventsService } from './events.js';
import { HybridRecommendations } from './hybrid_recommendations.js';
import { ImportedMatching } from './imported_matching.js';
import { Library } from './library.js';
import { MlGateway } from './ml_gateway.js';
import { Recommendations } from './recommendations.js';

@Module({
  controllers: [ApiController],
  providers: [
    Database, Accounts, Catalog, Library, Recommendations,
    EventsService, HybridRecommendations, MlGateway, ImportedMatching,
  ],
})
class AppModule {}

async function start() {
  const app = await NestFactory.create<NestExpressApplication>(
    AppModule, { bodyParser: false },
  );
  app.useBodyParser('json', { limit: '256kb' });
  const webOrigins = (process.env.QUBE_WEB_ORIGINS ?? 'http://localhost:8080,http://127.0.0.1:8080')
    .split(',').map((origin) => origin.trim()).filter(Boolean);
  app.enableCors({
    origin: webOrigins,
    credentials: true,
    methods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
    allowedHeaders: ['Authorization', 'Content-Type'],
  });
  app.enableShutdownHooks();
  await app.listen(Number(process.env.PORT ?? 3000), process.env.HOST ?? '127.0.0.1');
}

void start();
