// No remote pages or scripts. Pass only API calls to the native HTTPS client.
(async function () {
  const input = JSON.parse(Bridge.take())
  const options = { keepalive: false, autoload: false, fetch: async (url, opts) => {
    const r = JSON.parse(Bridge.call(url, opts.body, opts.headers['X-Hashcash'] || ''))
    return { ok: true, headers: { get: () => r.challenge }, json: () => JSON.parse(r.body) }
  }}
  let drive
  if (input.sid) drive = mega.Storage.fromJSON({ ...input, options })
  else drive = await new mega.Storage({ ...options, ...input }).ready
  await drive.reload(true)
  const { key, sid, user } = drive.toJSON()
  const files = []
  const pending = [drive.root]
  while (pending.length) {
    const f = pending.pop()
    if (f.directory) {
      for (const child of f.children || []) pending.push(child)
      continue
    }
    if (!f.name || !f.key || f.key.length !== 32 || f.size <= 0) continue
    const photo = /\.(jpg|jpeg|webp|png)$/i.test(f.name)
    if (!photo && !/\.(mp4|mov|m4v|webm|mkv|avi|ts)$/i.test(f.name) && !/^\d+$/.test(f.name)) continue
    files.push({ node:f.nodeId, name:f.name.slice(0,200), size:f.size, photo,
      fingerprint:String(f.attributes.c || ''), secret:f.key.toString('base64') })
    if (files.length > 12000) throw Error('limit')
  }
  Bridge.finish(JSON.stringify({ key, sid, user, files }))
})().catch(() => Bridge.finish(''))
