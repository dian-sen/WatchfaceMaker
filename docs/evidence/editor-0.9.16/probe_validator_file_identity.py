import json, os
from pathlib import Path
p=Path('docs/evidence/editor-0.9.16/unit-images-samples/unit-images-20261205T032718446614Z-9f9493a/band10/assets/0a6ba13c28dd3542146cede4a3566ea84771c5f55becda22e6cf6c2edbc898fd.png').resolve()
p=Path(chr(92)*2+'?'+chr(92)+str(p))
a=p.lstat()
fd=os.open(p,os.O_RDONLY|os.O_BINARY)
try:
    b=os.fstat(fd)
finally:
    os.close(fd)
c=p.lstat()
names=['st_dev','st_ino','st_size','st_mtime_ns','st_ctime_ns','st_file_attributes','st_nlink']
print(json.dumps({k:{n:getattr(v,n,None) for n in names} for k,v in [('before',a),('opened',b),('after',c)]},indent=2))