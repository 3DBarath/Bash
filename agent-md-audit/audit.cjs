const fs = require('node:fs')
const path = require('node:path')
const {createHash} = require('node:crypto')
const home = require('node:os').homedir()
const cache = path.join(home,'.bun/install/cache')
function tokenizer() {
  try { return require('gpt-tokenizer/encoding/o200k_base') }
  catch (error) {
    if (!fs.existsSync(cache)) throw error
    const version = fs.readdirSync(cache).find(name => name.startsWith('gpt-tokenizer@3.4.0@'))
    if (!version) throw error
    return require(path.join(cache,version,'cjs/encoding/o200k_base.js'))
  }
}
const {encode} = tokenizer()
const count = text => encode(text,{allowedSpecial:'all'}).length
module.exports = count
if (require.main !== module) return
const skip = new Set('.git .gradle .venv .next .cache .worktrees node_modules vendor build target dist __pycache__'.split(' '))
const entries = /^(agents?(\.override)?|claude|gemini)\.md$/i
const seen = new Map()
const files = []
function visit(file,explicit=false) {
  const stat = fs.lstatSync(file,{throwIfNoEntry:false})
  if (!stat && !explicit) return
  if (!stat) throw Error('Missing path: '+file)
  if (stat.isSymbolicLink()) return
  if (stat.isDirectory()) {
    for (const child of fs.readdirSync(file).sort())
      if (!skip.has(child)) visit(path.join(file,child))
    return
  }
  const name = path.basename(file)
  if (!stat.isFile() || !/\.(?:md|mdc|markdown)$/i.test(name)) return
  const kind = file.includes('/docs/i18n/') ? 'translation' : entries.test(name) ? 'entry' :
    /^skill\.md$/i.test(name) ? 'skill' : /^(architecture|contributing|handoff)\.md$/i.test(name) ||
    /\/(docs|rules|skills|agents|references|commands|workflows|instructions)\//i.test(file) || explicit ? 'reference' : 'other'
  if (!kind || seen.has(file)) return
  const data = fs.readFileSync(file)
  const sha256 = createHash('sha256').update(data).digest('hex')
  const item = {file,kind,tokens:count(data.toString()),sha256}
  if (seen.has(sha256)) item.duplicateOf = seen.get(sha256)
  else seen.set(sha256,file)
  seen.set(file,true)
  files.push(item)
}
const args = process.argv.slice(2)
const limit = Number(process.env.ENTRY_LIMIT || Infinity)
if (!args.length || !(limit > 0)) throw Error('Usage: ENTRY_LIMIT=1500 node audit.cjs PATH ...')
for (const arg of args) visit(path.resolve(arg),true)
files.sort((a,b)=>b.tokens-a.tokens)
console.log(JSON.stringify(files,null,2))
for (const kind of new Set(files.map(f=>f.kind))) {
  const rows = files.filter(f=>f.kind===kind)
  console.error(kind,rows.length,'files',rows.reduce((sum,f)=>sum+f.tokens,0),'o200k_base tokens')
}
for (const f of files) if (f.kind==='entry' && f.tokens>limit) {
  console.error('Over budget',f.tokens,f.file)
  process.exitCode=2
}
