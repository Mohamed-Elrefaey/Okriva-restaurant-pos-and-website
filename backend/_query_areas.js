const { PrismaClient } = require('@prisma/client');
const p = new PrismaClient();
p.area.findMany().then(a => { console.log(JSON.stringify(a, null, 2)); p.$disconnect(); }).catch(e => { console.error(e); p.$disconnect(); });
