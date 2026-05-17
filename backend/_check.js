const { PrismaClient } = require('@prisma/client');
const p = new PrismaClient();
p.user.findMany().then(u => {
  console.log('User count:', u.length);
  console.log(JSON.stringify(u.map(x => ({id: x.id, name: x.name, role: x.role})), null, 2));
  return p.$disconnect();
}).catch(e => {
  console.error(e);
  return p.$disconnect();
});
