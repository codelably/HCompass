const {test}=require('node:test');
const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const {join}=require('node:path');
const {stripTypeScriptTypes}=require('node:module');

const root=join(__dirname,'../kits/harness-ui/src/main');
const source=readFileSync(join(root,'ets/Timeline.ets'),'utf8')
  .replace(/^import [^;]*;/m,'').replace('export function','function');
const project=new Function(stripTypeScriptTypes(source)+'\nreturn transcriptRows;')();
function render(...kinds){
  const lines=kinds.map((kind,i)=>Object.freeze({kind,id:String(i),text:'line '+i}));
  return project({totalCount:()=>lines.length,getData:i=>lines[i]});
}

test('会话投影只合并相邻工具记录，保留末项状态及展开顺序',()=>{
  const rows=render('user','tool','saved','answer','user','tool','tool','tool','answer');
  assert.deepEqual(rows.map(row=>row.id),['0','2','3','4','7','8']);
  assert.deepEqual(rows[1].steps,['line 1','line 2']);
  assert.equal(rows[1].kind,'saved');
  assert.deepEqual(rows[4].steps,['line 5','line 6','line 7']);
  assert.equal(rows[4].text,'line 7');
});

test('空会话、审批和异常状态均不吞掉相邻记录',()=>{
  assert.deepEqual(render(),[]);
  const rows=render('tool','status','saved','user','tool','answer','tool');
  assert.equal(rows.length,7);
  assert.deepEqual(rows.filter(row=>row.steps).map(row=>row.steps),[['line 0'],['line 2'],['line 4'],['line 6']]);
});

test('独立 UI 与工作台在浅色和深色模式下使用同一套基础颜色',()=>{
  const read=(file,mode)=>JSON.parse(readFileSync(join(file,'resources',mode,'element/color.json'),'utf8')).color;
  for (const mode of ['base','dark']){
    const desk=read(join(__dirname,'../packages/harness-workbench/src/main'),mode);
    for (const item of read(root,mode)) {
      assert.equal(desk.find(c=>c.name===item.name.replace(/^hh_/,'wb_'))?.value,item.value);
    }
  }
});

const triggerSource=readFileSync(join(__dirname,'../packages/harness-workbench/src/main/ets/Triggers.ets'),'utf8')
  .replaceAll('export function','function');
const {composerTrigger,removeTrigger,commandChoices}=new Function(stripTypeScriptTypes(triggerSource.replace('export interface','interface'))+'\nreturn {composerTrigger,removeTrigger,commandChoices};')();

test('在光标处识别 @ 或 /，保留多行前后文，选区、路径与邮箱不触发',()=>{
  assert.equal(composerTrigger('@',-1).query,'');
  const draft='📎 资料\n@release.md，核对版本';
  const pos=draft.indexOf('，');
  assert.equal(composerTrigger(draft,pos).query,'release.md');
  assert.equal(removeTrigger(draft,pos,'@'),'📎 资料\n，核对版本');
  assert.equal(removeTrigger(draft,pos,'/'),draft);
  assert.equal(composerTrigger(draft,pos-1),undefined);
  assert.equal(composerTrigger('请总结 @release.md',-2),undefined);
  for(const text of ['aa@bb.com','@a@b','开头 @abc 结尾','@'+ 'a'.repeat(61),'a/b','/tmp/a']) {
    assert.equal(composerTrigger(text,-1),undefined);
  }
});
test('快捷操作只匹配已实现入口，保留 /summary 和普通路径',()=>{
  assert.equal(commandChoices('/').length,6);
  assert.deepEqual(commandChoices('/ag'),['/agents  智能体']);
  assert.deepEqual(commandChoices('/Fi'),['/files  文件与记忆']);
  assert.equal(commandChoices('请核对 /Fi 附件',7).length,1);
  assert.equal(removeTrigger('请核对 /Fi 附件',7,'/'),'请核对  附件');
  for(const text of ['/summary','/tmp/a','/files 参数','','//']) assert.deepEqual(commandChoices(text),[]);
});

test('代码高亮保持源文本不变，复杂代码回退到单个文本节点',()=>{
  const source=readFileSync(join(root,'ets/CodeBlock.ets'),'utf8').split('@ComponentV2')[0].replace('export function','function');
  const segments=new Function(stripTypeScriptTypes(source)+'\nreturn codeSegments;')();
  const code='export const a="a // b"; // note\n  return 0.3;';
  assert.equal(segments(code).map(t=>t.value).join(''),code);
  assert.equal(segments(code).find(t=>t.tone==='muted').value,'// note');
  assert.equal(segments('return '.repeat(400)).length,1);
  assert.equal(segments('a'.repeat(9000)).length,1);
});
