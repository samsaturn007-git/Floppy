// A single Box application and a single native callback. No user-selected destinations.
const client = '0isltk2skiuz9pjaqynxnfhfzj7zv4q9'
const local = 'http://127.0.0.1:53682/'
const enc = new TextEncoder()
const b64 = bytes => btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll('+','-').replaceAll('/','_').replace(/=+$/, '')
const decode = s => Uint8Array.from(atob(s.replaceAll('-','+').replaceAll('_','/')), c=>c.charCodeAt(0))
const random = n => crypto.getRandomValues(new Uint8Array(n))
const headers = {
  'Cache-Control':'no-store', 'Referrer-Policy':'no-referrer',
  'Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'",
  'X-Content-Type-Options':'nosniff'
}
function fail(status=400, error='invalid_request') {
  return Response.json({error},{status,headers})
}
function redirect(url, cookie) {
  return new Response(null,{status:303, headers:{...headers, Location:url.href,
    'Set-Cookie':'__Host-floppy='+cookie+'; Secure; HttpOnly; Path=/; SameSite=Lax; Max-Age='+(cookie?600:0)}})
}
function unique(params) {
  if (new Set(params.keys()).size !== params.size) throw Error()
  return Object.fromEntries(params)
}
// Authenticated encryption separates browser sessions, one-time codes and rotating refresh grants.
async function seal(key, kind, value, seconds) {
  const iv = random(12)
  const body = enc.encode(JSON.stringify({value,until:Date.now()+seconds*1000}))
  const cipher = await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:enc.encode(kind)},key,body)
  return b64(iv)+'.'+b64(cipher)
}
async function open(key,kind,text) {
  const parts = text.split('.')
  if(parts.length !== 2) throw Error()
  const plain = await crypto.subtle.decrypt({name:'AES-GCM',iv:decode(parts[0]),additionalData:enc.encode(kind)},key,decode(parts[1]))
  const data = JSON.parse(new TextDecoder().decode(plain))
  if(data.until <= Date.now()) throw Error()
  return data.value
}
async function handle(req,env) {
  const url = new URL(req.url)
  if(!env.ORIGIN || url.origin!==env.ORIGIN || url.protocol!=='https:') return fail(404)
  if(!env.BOX_SECRET || !env.SEAL_KEY || !env.LIMIT) return fail(503,'temporarily_unavailable')
  if(!(await env.LIMIT.limit({key:req.headers.get('CF-Connecting-IP') || 'unknown'})).success) return fail(429,'slow_down')
  const key = await crypto.subtle.importKey('raw',decode(env.SEAL_KEY),'AES-GCM',false,['encrypt','decrypt'])
  const callback = env.ORIGIN+'/callback'
  if(req.method==='GET' && url.pathname==='/health') return Response.json({ok:true},{headers})
  if(req.method==='GET' && url.pathname==='/authorize'){
    const p = unique(url.searchParams)
    if(p.client_id!==client || p.redirect_uri!==local || p.response_type!=='code' ||
      p.scope!=='root_readwrite' || p.code_challenge_method!=='S256' ||
      !/^[\w-]{43}$/.test(p.code_challenge||'') || !/^[\w-]{20,128}$/.test(p.state||'')) return fail()
    const nonce = b64(random(24))
    const session = await seal(key,'session',{nonce,state:p.state,challenge:p.code_challenge},600)
    const box = new URL('https://app.box.com/api/oauth2/authorize')
    box.search = new URLSearchParams({response_type:'code',client_id:client,redirect_uri:callback,scope:'root_readwrite',state:nonce})
    return redirect(box,session)
  }
  if(req.method==='GET' && url.pathname==='/callback'){
    const p = unique(url.searchParams)
    const cookie = /(?:^|;\s*)__Host-floppy=([^;]+)/.exec(req.headers.get('Cookie')||'')
    const session = await open(key,'session',cookie?.[1])
    if(p.state!==session.nonce) return fail()
    const dest = new URL(local)
    dest.searchParams.set('state',session.state)
    if(p.error) dest.searchParams.set('error','access_denied')
    else {
      if(!p.code || p.code.length>1024) return fail()
      dest.searchParams.set('code',await seal(key,'grant',{code:p.code,challenge:session.challenge},60))
    }
    return redirect(dest,'')
  }
  if(url.pathname!=='/token' || req.method!=='POST' || url.search) return fail(404)
  if(req.headers.has('Origin') || !/^application\/x-www-form-urlencoded(;|$)/i.test(req.headers.get('Content-Type')||'')) return fail()
  const size = Number(req.headers.get('Content-Length'))
  if(!size || size>8192) return fail(413)
  const p = unique(new URLSearchParams(await req.text()))
  if(p.client_id!==client || p.client_secret!==undefined) return fail()
  const body = new URLSearchParams({client_id:client,client_secret:env.BOX_SECRET,grant_type:p.grant_type})
  try {
    if(p.grant_type==='authorization_code'){
      const grant = await open(key,'grant',p.code)
      if(p.redirect_uri!==local || !/^[\w-]{43}$/.test(p.code_verifier||'') ||
        b64(await crypto.subtle.digest('SHA-256',enc.encode(p.code_verifier)))!==grant.challenge) return fail(400,'invalid_grant')
      body.set('code',grant.code)
      body.set('redirect_uri',callback)
    } else if(p.grant_type==='refresh_token'){
      body.set('refresh_token',await open(key,'refresh',p.refresh_token))
    } else return fail()
  } catch { return fail(400,'invalid_grant') }
  // Box consumes each authorization code or refresh token exactly once.
  try {
    const result = await fetch('https://api.box.com/oauth2/token',{method:'POST',body:body.toString(),headers:{'Content-Type':'application/x-www-form-urlencoded','Accept':'application/json'},redirect:'manual'})
    if(!result.ok) {
      const reason = await result.json().catch(()=>({}))
      if(['invalid_grant','invalid_client','invalid_request','invalid_scope'].includes(reason.error)) return fail(400,reason.error)
      return fail(503,'upstream_'+result.status)
    }
    const {access_token,refresh_token,expires_in} = await result.json()
    if(!access_token || !refresh_token || !(Number(expires_in)>0)) throw Error()
    return Response.json({access_token,token_type:'Bearer',expires_in,
      refresh_token:await seal(key,'refresh',refresh_token,60*86400)}, {headers})
  } catch { return fail(503,'exchange_failed') }
}
export default {async fetch(req,env) {
  try { return await handle(req,env) } catch { return fail() }
}}
