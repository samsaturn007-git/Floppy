import assert from 'node:assert/strict'
import worker from './worker.mjs'
const origin='https://broker.example'
const env={ORIGIN:origin,BOX_SECRET:'synthetic-secret',SEAL_KEY:crypto.getRandomValues(Buffer.alloc(32)).toString('base64url'),LIMIT:{limit:async()=>({success:true})}}
const client_id='0isltk2skiuz9pjaqynxnfhfzj7zv4q9'
const redirect_uri='http://127.0.0.1:53682/'
const call = (path,opts) => worker.fetch(new Request(origin+path,opts),env)
const token = fields => {
  const body = new URLSearchParams({client_id,...fields}).toString()
  return call('/token',{method:'POST',body,headers:{'Content-Type':'application/x-www-form-urlencoded','Content-Length':Buffer.byteLength(body)}})
}
const state='a'.repeat(22),code_verifier='b'.repeat(43)
const code_challenge=Buffer.from(await crypto.subtle.digest('SHA-256',Buffer.from(code_verifier))).toString('base64url')
const params={client_id,state,redirect_uri,response_type:'code',scope:'root_readwrite',code_challenge,code_challenge_method:'S256'}
const auth = p=>call('/authorize?'+new URLSearchParams({...params,...p}))
for(const bad of [{redirect_uri:'https://evil.example'},{code_challenge_method:'plain'},{scope:'manage_users'},{client_id:'bad'}])assert.equal((await auth(bad)).status,400)
const start=await auth({})
const location = r=>new URL(r.headers.get('Location'))
assert.equal(location(start).origin,'https://app.box.com')
assert.equal(location(start).searchParams.get('redirect_uri'),origin+'/callback')
const nonce=location(start).searchParams.get('state')
const opts={headers:{Cookie:start.headers.get('Set-Cookie').split(';')[0]}}
const callback='/callback?code=only-once&state='+nonce
assert.equal((await call(callback)).status,400)
assert.equal((await call(callback+'x',opts)).status,400)
const back=location(await call(callback,opts))
assert.equal(back.origin+'/',redirect_uri)
assert.equal(back.searchParams.get('state'),state)
assert(!back.href.includes('only-once'))
const grant={grant_type:'authorization_code',code:back.searchParams.get('code'),code_verifier,redirect_uri}
let count=0
globalThis.fetch=async (url,init)=>{
  assert.equal(url,'https://api.box.com/oauth2/token')
  assert.equal(init.redirect,'manual')
  assert.equal(new URLSearchParams(init.body).get('client_secret'),env.BOX_SECRET)
  if(++count===1)assert.equal(new URLSearchParams(init.body).get('code'),'only-once')
  else assert.equal(new URLSearchParams(init.body).get('refresh_token'),'private-1')
  return Response.json({access_token:'token-'+count,refresh_token:'private-'+count,expires_in:3600})
}
for(const bad of [{code_verifier:'z'.repeat(43)},{code:grant.code+'a'},{redirect_uri:'https://evil.example'},{grant_type:'client_credentials'}])assert.equal((await token({...grant,...bad})).status,400)
assert.equal(count,0)
const exchange=await token(grant)
assert.equal(exchange.headers.get('Cache-Control'),'no-store')
const first=await exchange.json()
assert.equal(first.access_token,'token-1')
assert(!JSON.stringify(first).includes('private-1'))
const refresh=refresh_token=>token({grant_type:'refresh_token',refresh_token})
assert.equal((await refresh(grant.code)).status,400)
assert.equal((await refresh('private-1')).status,400)
const next=await (await refresh(first.refresh_token)).json()
assert.equal(next.access_token,'token-2')
assert.notEqual(next.refresh_token,first.refresh_token)
assert.equal(count,2)
const now=Date.now()
Date.now=()=>now+610000
assert.equal((await token(grant)).status,400)
assert.equal((await call(callback,opts)).status,400)
env.LIMIT.limit=async()=>({success:false})
assert.equal((await auth({})).status,429)
console.log('PASS Box broker authorization, state cookie, redirect pinning, PKCE, expiry, encrypted refresh rotation and rate limiting')
