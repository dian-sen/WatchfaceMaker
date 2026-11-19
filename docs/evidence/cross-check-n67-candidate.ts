// Copy to the pinned band10-toolkit root and run with tsx.
// MAKER_N67_CANDIDATE_DIR=/isolated/path npx tsx cross-check-n67-candidate.ts
// Reference parser truncates the ID to 9 bytes; full identity is checked below.
import fs from 'node:fs';
import crypto from 'node:crypto';
import {inspectWatchFace} from './parser/binary.ts';
import {decodeImageBlock, decodeImageListBlock} from './parser/imageCodec.ts';
const root=process.env.MAKER_N67_CANDIDATE_DIR;
if(!root) throw Error('Set MAKER_N67_CANDIDATE_DIR');
const b=new Uint8Array(fs.readFileSync(root+'/band9pro-minimal.named.candidate.bin'));
const expected=JSON.parse(fs.readFileSync(root+'/band9pro-minimal.expected.json','utf8'));
const sha=(x:Uint8Array)=>crypto.createHash('sha256').update(x).digest('hex');
function check(ok:boolean,label:string){if(!ok)throw Error(label)}
check(sha(b)===expected.sha256,'candidate digest');
const fullId=Buffer.from(b.subarray(0x28,0x68)).toString('ascii').split('\0')[0];
const version=b[4]|b[5]<<8|b[6]<<16;
check(fullId===expected.runtimeId,'full ID');
check(version===expected.runtimeVersionCode,'version');
const report=inspectWatchFace(b);
check(report.warnings.length===0,'reference warnings');
check(report.faces.length===1&&report.header.namedFaces,'single named research face');
const face=report.faces[0];
const singles=face.definitions.filter(d=>d.type===2);
const lists=face.definitions.filter(d=>d.type===3);
const view=new DataView(b.buffer,b.byteOffset,b.byteLength);
const frames=[
 [decodeImageBlock(b,view.getUint32(0x20,true))],
 ...singles.map(d=>[decodeImageBlock(b,d.offset)]),
 ...lists.map(d=>decodeImageListBlock(b,d.offset)),
];
check(frames.length===expected.sourceFrameSha256.length,'resource count');
let compared=0;
for(let i=0;i<frames.length;i++){
 check(frames[i].length===expected.sourceFrameSha256[i].length,'frame count');
 for(let j=0;j<frames[i].length;j++){
  check(sha(frames[i][j].rgba)===expected.sourceFrameSha256[i][j],`pixels ${i}/${j}`);
  if(expected.requireIndexedPalette)check(frames[i][j].sign===0x10,'palette-only');
  compared++;
 }
}
const numbers=face.elements.filter(e=>e.kind==='number');
check(numbers.length===expected.numbers.length,'number count');
for(let i=0;i<numbers.length;i++){
 const actual=numbers[i],wanted=expected.numbers[i];
 check(actual.dataSource===({hour:'0811',minute:'1011'}[wanted.source]),'source');
 check(actual.x===wanted.x&&actual.y===wanted.y,'anchor');
 check(actual.details?.digits===wanted.digits&&actual.details?.leadingZero===wanted.leadingZero,'flags');
 check(actual.details?.align===({right:0,left:1,center:2}[wanted.alignment]),'alignment');
 check(actual.details?.imageListIndex===wanted.listIndex,'list ref');
}
console.log(JSON.stringify({sha256:sha(b),bytes:b.length,fullId,runtimeVersionCode:version,referenceTruncatedId:report.header.id,referenceWarnings:report.warnings,comparedImageFrames:compared,allOriginalPixelsEqual:true,deviceValidated:false,deviceInstallAvailable:false}));
