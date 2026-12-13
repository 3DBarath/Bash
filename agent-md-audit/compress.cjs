const fs = require('node:fs')
const path = require('node:path')
const count = require('./audit.cjs')
const assert = require('node:assert/strict')

function split(text, ref, selected) {
  const sections = [{body:''}]
  const level = [...selected].some(x=>x.startsWith('### ')) ? 3 : 2
  if (level===3 && [...selected].some(x=>!x.startsWith('### '))) throw Error('Use one heading level per pass')
  let fence = '', comment = false
  for (const line of text.match(/[^\n]*\n|[^\n]+$/g) || []) {
    const clean = line.trimEnd()
    if (fence) {
      if (new RegExp('^ {0,3}'+fence[0]+'{'+fence.length+',}$').test(clean)) fence=''
    } else if (comment || clean.includes('<!--')) {
      comment = !clean.includes('-->')
    } else {
      fence = clean.match(/^ {0,3}(`{3,}|~{3,})/)?.[1] || ''
      const heading = clean.match(/^(#{1,3})\s+(.+)$/)
      if (!fence && heading && heading[1].length<=level) {
        sections.push({title:heading[1].length===level ? (level===3 ? clean : heading[2].trim()) : '',body:''})
      }
    }
    sections.at(-1).body += line
  }
  if (fence || comment) throw Error('Unclosed fence or HTML comment')
  const eol = text.includes('\r\n') ? '\r\n' : '\n'
  let entry='', reference='', rebuilt=''
  for (const section of sections) {
    const {title,body} = section
    if (title && selected.has(title)) {
      const pointer = 'Read `'+ref+'` before work related to **'+title.replace(/^### /,'')+'**.'+eol+(section===sections.at(-1)?'':eol)
      entry += pointer
      reference += body
      section.pointer = pointer
    } else entry += body
  }
  if (reference) reference+=(reference.endsWith('\n')?'':eol)+'<!-- End of reference -->'+eol
  let left=entry, right=reference
  for (const {body,pointer} of sections) {
    assert(left.startsWith(pointer || body))
    left=left.slice((pointer || body).length)
    if (pointer) {
      rebuilt+=right.slice(0,body.length)
      right=right.slice(body.length)
    } else rebuilt+=body
  }
  assert.equal(left,'')
  assert(!reference || right.trim()==='<!-- End of reference -->')
  assert.equal(rebuilt,text)
  return {entry,reference}
}
module.exports=split
if (require.main !== module) return
const args=process.argv.slice(2)
const apply=args.includes('--apply')
const selected=new Set(args.filter(x=>x.startsWith('--move=')).map(x=>x.slice(7)))
const paths=args.filter(x=>!x.startsWith('--'))
if (!paths.length || !selected.size || args.some(x=>x.startsWith('--') && x!=='--apply' && !x.startsWith('--move=')))
  throw Error('Usage: ./compress.sh [--apply] --move="Section title" FILE ...')
for (const name of new Set(paths.map(p=>path.resolve(p)))) {
  const stat=fs.lstatSync(name)
  if (!stat.isFile() || stat.nlink!==1 || !/^[\w.-]+\.(md|markdown)$/i.test(path.basename(name)))
    throw Error('Expected a regular Markdown file: '+name)
  const raw=fs.readFileSync(name)
  const text=raw.toString()
  assert(raw.equals(Buffer.from(text)) && !text.includes('\0'),'Expected UTF-8 text')
  const dest=name.replace(/\.[^.]+$/,'.reference.md')
  const {entry,reference}=split(text,path.basename(dest),selected)
  const before=count(text), after=count(entry)
  console.log(name,before,'->',after,'entry tokens;',count(reference),'deferred')
  if (!apply || after>=before || !reference) continue
  assert(fs.readFileSync(name).equals(raw),'Source changed')
  fs.mkdirSync('/tmp/codex',{recursive:true})
  const tmp=fs.mkdtempSync('/tmp/codex/compress-')+'/original'
  fs.writeFileSync(tmp,raw,{mode:0o600})
  console.log('Backup:',tmp)
  fs.writeFileSync(dest,reference,{flag:'wx',mode:stat.mode})
  try {
    assert.equal(fs.readFileSync(dest,'utf8'),reference)
    assert(fs.readFileSync(name).equals(raw),'Source changed')
    fs.writeFileSync(name,entry,{flag:'w'})
    assert.equal(fs.readFileSync(name,'utf8'),entry)
  } catch (error) {
    console.error('Check source and reference before retrying. Backup:',tmp)
    throw error
  }
}
