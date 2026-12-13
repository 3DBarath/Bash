const fs = require('node:fs')
const assert = require('node:assert/strict')
const {spawnSync} = require('node:child_process')
fs.mkdirSync('/tmp/codex',{recursive:true})
const root = fs.mkdtempSync('/tmp/codex/audit-')
try {
  for (const d of ['docs/i18n','node_modules']) fs.mkdirSync(root+'/'+d,{recursive:true})
  for (const f of ['AGENTS.md','CLAUDE.md','docs/i18n/GEMINI.md','node_modules/SKILL.md','docs/test.md'])
    fs.writeFileSync(root+'/'+f,'hello world')
  fs.symlinkSync(root,root+'/cycle')
  for (const limit of [1,2]) {
    const output = fs.openSync(root+"/output","w")
    const run = spawnSync(process.execPath,[__dirname+'/audit.cjs',root,root],{stdio:["ignore",output,"inherit"],env:{...process.env,ENTRY_LIMIT:String(limit)}})
    fs.closeSync(output)
    if (run.error) throw run.error
    assert.equal(run.status,limit===1?2:0)
    const rows = JSON.parse(fs.readFileSync(root+"/output","utf8"))
    assert.deepEqual(rows.map(r=>r.kind).sort(),['entry','entry','reference','translation'])
    assert.equal(rows.filter(r=>r.duplicateOf).length,3)
  }
} finally { fs.rmSync(root,{recursive:true}) }
