const http = require('http');

async function fetchJson(url) {
  return new Promise((resolve, reject) => {
    http.get(url, (res) => {
      let data = '';
      res.on('data', (chunk) => data += chunk);
      res.on('end', () => {
        try { resolve({ status: res.statusCode, body: JSON.parse(data) }); }
        catch { resolve({ status: res.statusCode, body: data }); }
      });
    }).on('error', reject);
  });
}

async function main() {
  console.log('=== TESTING API ENDPOINTS ===\n');

  const base = process.argv[2] || 'http://localhost:5000';

  // Test 1: Debug endpoint (no auth)
  console.log('1. GET /api/debug/users (no auth)');
  try {
    const r = await fetchJson(`${base}/api/debug/users`);
    console.log(`   Status: ${r.status}`);
    console.log(`   Users found: ${r.body.count}`);
    if (r.body.users?.length > 0) {
      r.body.users.forEach(u => console.log(`     - ${u.name} (${u.role})`));
    }
  } catch (e) {
    console.log(`   ❌ Failed: ${e.message}`);
  }

  // Test 2: Health check
  console.log('\n2. GET /api/health');
  try {
    const r = await fetchJson(`${base}/api/health`);
    console.log(`   Status: ${r.status}`);
    console.log(`   Body: ${JSON.stringify(r.body)}`);
  } catch (e) {
    console.log(`   ❌ Failed: ${e.message}`);
  }

  console.log('\n=== DONE ===');
}

main().catch(console.error);
