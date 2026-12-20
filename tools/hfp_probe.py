import socket, ssl, struct, time, json, sys
def enc_len(n):
    out=b''
    while True:
        b=n%128; n//=128
        if n: b|=128
        out+=bytes([b])
        if not n: return out
def s(x): x=x.encode(); return struct.pack('!H',len(x))+x
ctx=ssl.create_default_context()
sock=ctx.wrap_socket(socket.create_connection(('mqtt.hsl.fi',8883),timeout=15),server_hostname='mqtt.hsl.fi')
cid='probe%d'%int(time.time())
var=s('MQTT')+bytes([4,2])+struct.pack('!H',60)+s(cid)
sock.sendall(bytes([0x10])+enc_len(len(var))+var)
def read_pkt():
    h=sock.recv(1)
    if not h: raise EOFError
    mult=1;n=0
    while True:
        b=sock.recv(1)[0]; n+=(b&127)*mult; mult*=128
        if not b&128: break
    d=b''
    while len(d)<n: d+=sock.recv(n-len(d))
    return h[0],d
print('connack',read_pkt())
topic=sys.argv[1]; dur=float(sys.argv[2])
p=struct.pack('!H',1)+s(topic)+bytes([0])
sock.sendall(bytes([0x82])+enc_len(len(p))+p)
end=time.time()+dur
while time.time()<end:
    try: t,d=read_pkt()
    except socket.timeout: break
    if t>>4==3:
        tl=struct.unpack('!H',d[:2])[0]
        print(d[2:2+tl].decode(),'|',d[2+tl:].decode())
