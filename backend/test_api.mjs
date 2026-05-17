import http from 'http';

const options = {
  hostname: 'localhost',
  port: 4000,
  path: '/api/auth/login',
  method: 'POST',
  headers: { 'Content-Type': 'application/json' }
};

const req = http.request(options, res => {
  let data = '';
  res.on('data', chunk => data += chunk);
  res.on('end', () => {
    const login = JSON.parse(data);
    console.log('Login response:', JSON.stringify(login, null, 2).slice(0, 200));
    
    const token = login.token;
    if (!token) {
      console.log('NO TOKEN - login failed');
      return;
    }
    
    // Now call customers
    const opts2 = {
      hostname: 'localhost', port: 4000, path: '/api/customers',
      headers: { 'Authorization': `Bearer ${token}` }
    };
    http.get(opts2, res2 => {
      let d2 = '';
      res2.on('data', chunk => d2 += chunk);
      res2.on('end', () => {
        try {
          const customers = JSON.parse(d2);
          console.log(`Customers count: ${customers.length}`);
          if (customers.length > 0) {
            console.log('First customer:', JSON.stringify(customers[0], null, 2));
          }
        } catch(e) {
          console.log('Parse error:', e.message);
          console.log('Raw response:', d2.slice(0, 500));
        }
      });
    });
  });
});

req.write(JSON.stringify({ pin: '1111', appType: 'admin', restaurantSlug: 'qasr-alsham' }));
req.end();
