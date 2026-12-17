const ORIGIN = 'https://pingah.pages.dev';
const hosts = [
 ['Riyadh','Mobily Sulimaniyah','sulm.myspeed.net.sa.prod.hosts.ooklaserver.net:8080'],
 ['Riyadh','Zain','speedtest-riyadhnew.sa.zain.com.prod.hosts.ooklaserver.net:8080'],
 ['Riyadh','GO','speedtest.go.com.sa.prod.hosts.ooklaserver.net:8080'],
 ['Riyadh','STC','speedtest.saudi.net.sa:8080'],
 ['Riyadh','Mobily','ryd.myspeed.net.sa.prod.hosts.ooklaserver.net:8080'],
 ['Dammam','Mobily','dam.myspeed.net.sa.prod.hosts.ooklaserver.net:8080'],
 ['Dammam','Zain','speedtest-dammamnew.sa.zain.com.prod.hosts.ooklaserver.net:8080'],
 ['Dammam','STC','dam-speedtest.saudi.net.sa:8080'],
 ['Khobar','STC','khobar-speedtest.saudi.net.sa:8080'],
 ['Khobar','Mobily','khobar.myspeed.net.sa.prod.hosts.ooklaserver.net:8080'],
 ['Dhahran','Mobily','dah.myspeed.net.sa.prod.hosts.ooklaserver.net:8080'],
 ['Jeddah','Zain','speedtest-jeddahnew.sa.zain.com.prod.hosts.ooklaserver.net:8080'],
 ['Jeddah','Mobily','jed.myspeed.net.sa.prod.hosts.ooklaserver.net:8080'],
 ['Jeddah','STC','jed-speedtest.saudi.net.sa:8080'],
];
for (const [city, sp, host] of hosts) {
  let acao;
  try { const x = await fetch(`https://${host}/hello`, { headers: { Origin: ORIGIN }, signal: AbortSignal.timeout(6000) }); acao = `${x.status} ${x.headers.get('access-control-allow-origin')}`; } catch (e) { acao = 'ERR ' + (e.cause?.code || e.name); }
  console.log(`${/pingah|\*/.test(acao) ? 'OK ' : 'NO '} ${city.padEnd(8)} ${sp.padEnd(20)} ${host} [${acao}]`);
}
