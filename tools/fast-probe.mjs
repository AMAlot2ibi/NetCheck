const html = await (await fetch('https://fast.com/')).text();
const js = html.match(/src="(\/app-[^"]+\.js)"/)?.[1];
const code = await (await fetch('https://fast.com' + js)).text();
const token = code.match(/token:"([a-zA-Z0-9]+)"/)?.[1];
const api = `https://api.fast.com/netflix/speedtest/v2?https=true&token=${token}&urlCount=5`;
const ips = ['37.224.10.1', '51.36.1.1', '188.48.1.1', '2a02:9b0::1'];
const show = async (label, headers) => {
  try { const j = await (await fetch(api, { headers })).json();
    console.log(label, '| client:', j.client?.location?.city, j.client?.location?.country, j.client?.ip, '| targets:', j.targets.map(t => t.location.city + ',' + t.location.country).join(' ; '), '|', j.targets[0]?.url.split('/')[2]);
  } catch (e) { console.log(label, 'ERR', e.message); }
};
await show('plain', {});
for (const ip of ips) for (const h of ['X-Forwarded-For', 'X-Real-IP', 'True-Client-IP', 'Client-IP']) await show(`${h}=${ip}`, { [h]: ip });
