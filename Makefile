.PHONY: build up up-d dev down logs seed

build:
	docker compose build

up:
	docker compose up -d
	docker compose logs -f api

up-d:
	docker compose up -d

dev:
	docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d

down:
	docker compose down -v

logs:
	docker compose logs -f

seed:
	docker compose exec api npx ts-node --transpile-only prisma/seed.ts

reset:
	docker compose down -v
	docker compose up -d
	docker compose logs -f api
