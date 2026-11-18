import fs from 'node:fs';
import crypto from 'node:crypto';
import {inspectWatchFace} from './parser/binary.ts';
import {decodeImageBlock,decodeImageListBlock} from './parser/imageCodec.ts';
const sha=(bytes:Uint8Array)=>crypto.createHash('sha256').update(bytes).digest('hex');
function check(ok:boolean,message:string){if(!ok)throw Error(message)}
// Copy this script into the pinned band10-toolkit root, then:
// MAKER_SCENE_DIR=/path/to/generated-scenes npx tsx cross-check-maker-scene.ts
const root=process.env.MAKER_SCENE_DIR;
if(!root)throw Error('Set MAKER_SCENE_DIR to generated Dart test fixtures');
for(const name of ['band9','band9pro']) {
 const b=new Uint8Array(fs.readFileSync(`${root}/${name}.experimental.face`));
 const expected=JSON.parse(fs.readFileSync(`${root}/${name}.json`,'utf8'));
 const r=inspectWatchFace(b); check(r.warnings.length===0,'warnings '+r.warnings);
 const face=r.faces[0], numbers=face.elements.filter(e=>e.kind==='number');
 check(numbers.length===expected.numbers.length,'number count');
 const header=new DataView(b.buffer,b.byteOffset,b.byteLength);
 check(sha(decodeImageBlock(b,header.getUint32(0x20,true)).rgba)===expected.preview,'preview pixels');
 const singles=face.definitions.filter(d=>d.type===2),lists=face.definitions.filter(d=>d.type===3);
 check(singles.length===expected.singles.length,'single count');
 for(let i=0;i<singles.length;i++)check(sha(decodeImageBlock(b,singles[i].offset).rgba)===expected.singles[i],`single pixels ${i}`);
 let digits=0;
 for(let i=0;i<numbers.length;i++) {
  const e=numbers[i],ex=expected.numbers[i];
  check(e.dataSource===ex.source&&e.x===ex.x&&e.y===ex.y,`source/anchor ${i}`);
  check(e.details?.align===({right:0,left:1,center:2}[ex.align]),`align ${i}`);
  const frames=decodeImageListBlock(b,lists[e.details!.imageListIndex as number].offset);
  check(frames.length===10,'ten digits');
  for(let j=0;j<10;j++){check(sha(frames[j].rgba)===ex.digits[j],`digit pixels ${i}/${j}`);digits++}
 }
 console.log(JSON.stringify({profile:name,warnings:r.warnings,numberSources:numbers.map(n=>n.dataSource),staticImages:singles.length,decodedDigitFrames:digits,previewPixels:'equal',allPixels:'equal'}));
}
