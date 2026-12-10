# QuickServe POS

A restaurant point of sale platform: a Windows app for the restaurant, a web ordering app for customers, and one Node API that keeps them in sync over Socket.IO.

![user guide](QuickServe%20installer/output/RESTOPOS.png)

## What is in the repo

| Part | Path | Stack |
|---|---|---|
| Restaurant app | `restaurant_system/` | Flutter for Windows |
| Customer ordering | `customer_Web/` | Flutter Web |
| Shared Dart code | `shared/` | Dart package used by both apps |
| API | `backend/` | Node, TypeScript, Express, Prisma, Socket.IO |
| Installers | `QuickServe%20installer/` | Inno Setup scripts for server and client |

## Features

Restaurant app screens: POS with sizes and extras, orders, areas and tables, delivery with drivers, unpaid orders, categories and products, global extras, offers, slides, customers, expenses, reports, users, settings, web visibility, a setup wizard (first user, local login, server setup) and a developer area (dashboard, users, login).

The backend keeps restaurants and branches, categories, products and sizes, areas, drivers, global extras, customers and addresses, shifts and orders, and pushes new web orders to the restaurant app over Socket.IO.

## Tech stack

- Flutter for Windows and Flutter Web, `provider` for state, `dio` for HTTP, `socket_io_client` for live orders
- Node, TypeScript, Express, Prisma (SQLite for a single branch, Postgres for a server install), Socket.IO, Zod validation, API key auth for devices
- Inno Setup installers: `quickserve_setup.iss` for the restaurant client, `server_setup.iss` for the API host

## Run it

API:

```bash
cd backend
npm install
npx prisma migrate deploy
npm run db:seed:demo
npm run dev
```

`SEED_MODE` picks the seed: `empty`, `minimal`, `demo`, or interactive with `npm run db:seed:interactive`.

Restaurant app:

```bash
cd restaurant_system
flutter pub get
flutter run -d windows
```

Customer web app:

```bash
cd customer_Web
flutter pub get
flutter run -d chrome
```

Helper scripts at the root: `build-web.bat`, `build-server.bat`, `build-installer.bat`, plus `docker-compose.yml` and `docker-compose.dev.yml` for the API.

## Docs in the repo

- `AUDIT_REPORT.md` records a full pass over the code: duplicate Prisma clients, JWT refresh, `print` calls in release builds
- `docs/PRINT_SYSTEM_VERIFICATION.md` covers receipt printing
- `docs/UI_UX_SPECIFICATION.md` describes the screen layouts
- `QuickServe installer/` holds the Inno Setup scripts, the icon and the Arabic and English user guides (PDF)

## Author

Built by [Mohamed Elrefaey](https://github.com/Mohamed-Elrefaey), Flutter developer.
[LinkedIn](https://www.linkedin.com/in/mohamed-elrefaey-flutter/) · [Portfolio](https://mohamedelrefaey.surge.sh)
