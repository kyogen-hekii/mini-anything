import zlib,sys
def encode(b):
 raw=(len(b).to_bytes(2,'big')+b+zlib.crc32(b).to_bytes(4,'big')).hex()
 return 'Q'+''.join(chr(65+int(c,16)) for c in raw)+'R'
for message in ['123456789','漢字\n🚀','日本語です。','a'*1024]:
 print('ok',encode(message.encode()),message.encode().hex(),sep='\t')
for data in [b'',b'\x00',b'\xc0\xaf',b'\x07',b'\x7f',b'a'*1025]:
 print('bad',encode(data),'-',sep='\t')
x=encode('折り返し'.encode())
for f in [x[:6]+x[7:],x[:8]+x[7:],x[:-1],x[:-2]+'AB'[x[-2]=='A']+'R',x[:9]+'Z'+x[10:]]:
 print('bad',f,'-',sep='\t')
print('gap',x,'-',sep='\t')
