const fs = require('node:fs')
const path = require('node:path')
const assert = require('node:assert/strict')
const base = '/usr/share/omarchy'
const raw = fs.readFileSync(process.argv[2], 'utf8')
for (const file of [base + '/shell/plugins/menu/MenuModel.js',
  path.join(process.env.HOME, '.config/omarchy/plugins/vetro.menu/MenuModel.js')]) {
  if (!fs.existsSync(file)) continue
  const model = require(file)
  const defaults = model.parseMenuJsonc(fs.readFileSync(base + '/default/omarchy/omarchy-menu.jsonc','utf8'))
  const {items,itemOrder} = model.mergeMenuSources(defaults, model.parseMenuJsonc(raw))
  assert.equal(items.plugins.parent, 'root')
  assert(model.isVisible(items,itemOrder,{},items.plugins))
  assert(items['setup.plugin.add'].action)
  for (const mode of ['browse','install']) {
    const entry = items['plugins.'+mode]
    assert.equal(entry.parent,items.plugins.target)
    assert.equal(items[entry.parent].label,'Plugins')
    assert(model.isVisible(items,itemOrder,{},entry))
    assert(model.matchesQuery(entry,mode+' plugins',true))
    assert.equal(entry.action, "omarchy-shell shell summon io.github.parkerrdev.plugins '" + JSON.stringify({mode}) + "'")
    if (model.summonAction) assert.equal(JSON.parse(model.summonAction(entry.action).payload).mode,mode)
  }
  console.log(file, 'Both marketplace routes passed')
}
