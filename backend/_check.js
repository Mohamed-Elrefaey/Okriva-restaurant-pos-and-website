const { PrismaClient } = require('@prisma/client');
const p = new PrismaClient();
(async () => {
  try {
    const tables = ['Restaurant','Branch','Category','Product','Customer','Order','User','Area','Driver','GlobalExtra'];
    for (const t of tables) {
      try {
        const count = await p[t.toLowerCase()].count();
        console.log(t + ':', count);
      } catch(e) {
        console.log(t + ': ' + (e.code || '') + ' - ' + e.message.substring(0,80));
      }
    }
  } catch(e) {
    console.log('Fatal:', e.message);
  }
})();
