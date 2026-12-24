// 只传递有限类别和坐标。编译器原文、绝对路径、测试标题及断言值始终留在工作站。
function diagnostics(phase,log,names) {
  if (!['test','build'].includes(phase)) return [];
  const records=new Set();
  const coord=value=>Number.isSafeInteger(+value) && +value>=1 && +value<=999999 ? +value : 0;
  const lines=log.replace(/\x1b\[[0-9;]*m/g,'').replaceAll('\\','/').split(/\r?\n/);
  for (let i=0;i<lines.length && records.size<4;i++) {
    const line=lines[i].trim();
    if (phase==='test') {
      const fail=/^not ok (\d+)(?:\s|$)/.exec(line);
      if (!fail || /# (?:TODO|SKIP)\b/i.test(line) || !coord(fail[1])) continue;
      let assertion=false;
      for(let j=i+1;j<Math.min(i+30,lines.length);j++) {
        if (/^\s*(?:not )?ok \d+/.test(lines[j])) break;
        if (/^\s*code:\s*['"]?ERR_ASSERTION['"]?\s*$/.test(lines[j])) assertion=true;
      }
      records.add('diagnostic '+(assertion?'assertion':'test')+' '+coord(fail[1])+' 0 0');
    } else if (/(?:ArkTS:ERROR|ArkTS Compiler Error|error TS\d+|Error Message:|\.ets:\d+:\d+.*error)/i.test(line)) {
      const context=lines.slice(i,i+5).join('\n');
      const match=/([^\n]+?\.(?:ets|ts)):(\d{1,6}):(\d{1,6})\b/i.exec(context);
      if (!match) continue;
      const hint=context.slice(0,match.index+match[0].length+280);
      const kind=/not assignable|type mismatch|argument of type/i.test(hint)?'type':
        /cannot find|does not exist|unresolved|not defined/i.test(hint)?'missing':
        /syntax|expected|unexpected token/i.test(hint)?'syntax':'arkts';
      const index=names.findIndex(name=>match[1]===name || match[1].endsWith('/'+name) || match[1].endsWith(' '+name));
      const row=coord(match[2]),column=coord(match[3]);
      if (row && column) records.add('diagnostic '+kind+' '+(index+1)+' '+row+' '+column);
    }
  }
  return [...records];
}

module.exports={diagnostics};
