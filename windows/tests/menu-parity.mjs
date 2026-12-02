import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';
import {fileURLToPath} from 'node:url';
const root=path.resolve(path.dirname(fileURLToPath(import.meta.url)),'../..');
const output=process.argv[2];
let count=0;
for(const language of ['zh-Hans','zh-Hant','en']){
  const source=fs.readFileSync(path.join(root,'macos/Localizations',`${language}.lproj/Localizable.strings`),'utf8');
  const catalog=JSON.parse(fs.readFileSync(path.join(root,'windows/assets/localizations',`${language}.json`)));
  for(const match of source.matchAll(/^"((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)"\s*;/gm)){
    const key=JSON.parse(`"${match[1]}"`),value=JSON.parse(`"${match[2]}"`);
    assert.equal(catalog[key],value,`${language}: ${key}`);count++;
  }
  const t=key=>catalog[key]??key;
  const rows=JSON.parse(fs.readFileSync(path.join(output,'menus',`${language}.json`)));
  const expected=['隐藏桌宠','外观','鼠标用手','键盘类型','键盘朝向','桌宠模型…',null,'按键气泡','点击穿透','鼠标移入隐藏','全屏时自动隐藏','密码框暂停监控','输入监控','输入监控已暂停','打开输入监控设置…',null,'桌宠位置','桌宠大小…','帧率','显示器',null,'语言','登录时启动','使用引导…',t('退出%@').replace('%@',t('猫咪键盘'))];
  assert.equal(rows.length,expected.length);
  rows.forEach((row,index)=>{if(expected[index]===null)assert.equal(row.separator,true);else assert.equal(row.label.trim(),t(expected[index]),`${language} menu index ${index}`);});
  const children=key=>rows.find(row=>row.label===t(key)).children;
  assert.deepEqual(children('鼠标用手').map(row=>row.label),['右手操作','左手操作'].map(t));
  assert.deepEqual(children('桌宠位置').map(row=>row.label),['左上角','右上角','屏幕中心','左下角','右下角','自由拖动'].map(t));
  assert.deepEqual(children('帧率').map(row=>row.label),[30,60,90].map(value=>t('%ld 帧').replace('%ld',value)).concat(t('无限制')));
  const appearance=children('外观');
  assert.deepEqual(appearance[0].children.map(row=>row.label),['橘猫','黑猫','白猫','三花猫'].map(t));
  assert.deepEqual(appearance[1].children.map(row=>row.label),['无麦耳机','有麦耳机'].map(t));
  assert.equal(rows.find(row=>row.label===t('打开输入监控设置…')).enabled,false);
}
console.log(`PASS ${count} macOS translations and 3 native menu trees`);
