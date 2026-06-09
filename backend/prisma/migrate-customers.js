const path = require('path');

// Old backend database
const oldDbPath = path.resolve(__dirname, '../../../pos resturant/backend/prisma/dev.db');
// New backend database (reset with correct schema)
const newDbPath = path.resolve(__dirname, '../dev.db');

const Database = require('better-sqlite3');
// Try to find better-sqlite3 or use sql.js
let db1, db2;
try {
  const Database = require('better-sqlite3');
  db1 = new Database(oldDbPath);
  db2 = new Database(newDbPath);
} catch(e1) {
  console.log('better-sqlite3 not available, trying sql.js');
  try {
    const initSqlJs = require('sql.js');
    // This won't work easily
  } catch(e2) {
    console.log('No SQLite library available');
    process.exit(1);
  }
}

// Read customers from old DB
const oldBranchId = 'cmpv755l0005f10cfquabmzgr';
const newBranchId = 'cmq45r9d50002cftajx49jnhb';

const customers = db1.prepare('SELECT id, name, phone FROM Customer').all();
console.log(`Found ${customers.length} customers in old DB`);

const insert = db2.prepare('INSERT INTO Customer (id, name, phone, branchId) VALUES (?, ?, ?, ?)');
const insertMany = db2.transaction((rows) => {
  for (const c of rows) {
    insert.run(c.id, c.name || c.phone, c.phone, newBranchId);
  }
});

insertMany(customers);
console.log(`Copied ${customers.length} customers to new DB`);
