#!/usr/bin/env python3
"""Exercises the actual executable with an isolated export and a mock host socket."""
import datetime as dt
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import sys
import tempfile
import time

binary = Path(sys.argv[1]).resolve()
def iso(seconds):
    return dt.datetime.fromtimestamp(seconds, dt.timezone.utc).isoformat(timespec='seconds').replace('+00:00', 'Z')

with tempfile.TemporaryDirectory(prefix='ps-dl-', dir='/tmp') as folder:
    root = Path(folder)
    export = root / 'shifts.json'
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.bind(str(root / 'host.sock'))
    sock.listen(1)
    sock.settimeout(10)
    now = int(time.time())
    def publish(state='ready', shifts=None, sync=None):
        value = dict(schemaVersion=1, generation=str(time.time()), generatedAt=iso(time.time()),
                     lastSuccessfulSyncAt=iso(sync or time.time()), syncState=state,
                     coverageStart=iso(now-3600), coverageEnd=iso(now+86400),
                     shifts=shifts if shifts is not None else [dict(id='a',start=iso(now+3),end=iso(now+7)),
                                                              dict(id='b',start=iso(now+7),end=iso(now+300))])
        temp = root / 'pending.json'
        temp.write_text(json.dumps(value))
        temp.replace(export)
    publish()
    env = dict(os.environ, DYNAMICLAKE_JSON_SOCKET=str(root / 'host.sock'), DYNAMICLAKE_PLUGIN_FEATURES='lake,lakeLayout,numericText')
    process = subprocess.Popen([str(binary), '--export-path', str(export)], env=env,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    connection = None
    try:
        connection, _ = sock.accept()
        connection.settimeout(12)
        def exact(count):
            data = b''
            while len(data) < count:
                part = connection.recv(count-len(data))
                assert part, 'plugin disconnected'
                data += part
            return data
        def until(predicate):
            deadline = time.monotonic()+12
            while time.monotonic() < deadline:
                length, = struct.unpack('>I', exact(4))
                assert length < 65536
                obj = json.loads(exact(length))
                # Fragmented host responses exercise the inbound frame decoder.
                reply = json.dumps(dict(schemaVersion=1,type='response',ok=True)).encode()
                frame = struct.pack('>I',len(reply))+reply
                connection.sendall(frame[:2]); connection.sendall(frame[2:])
                if predicate(obj): return obj
            raise AssertionError('Expected message missing')
        lake = until(lambda x:x['type']=='lake')['lake']
        assert lake['hideHeader'] is True
        assert lake['content'][0]['children'][-1]['type'] == 'timer'
        assert lake['content'][1]['type'] == 'progress'
        assert len(lake['content'][2]['children'][0]['text']) == 5
        created = until(lambda x:x['type']=='create')
        assert ' → ' in created['surfaces']['sneakPeek']['center']['text']
        assert len(created['surfaces']['sneakPeek']['center']['text']) == 13
        assert created['size'] == 'small'
        assert created['surfaces']['compactLiveActivity']['leftSlot']['systemImage'] == 'briefcase.fill'
        badge = created['surfaces']['compactLiveActivity']['rightSlot']
        assert badge['type'] == 'text' and badge['style'] == 'numeric'
        assert len(badge['text']) == 5
        active = until(lambda x:x['type']=='update')
        assert active['surfaces']['compactLiveActivity']['rightSlot']['type'] == 'timer'
        adjacent = until(lambda x:x['type']=='update')
        assert adjacent['surfaces']['compactLiveActivity']['rightSlot']['endDate'] == iso(now+300)
        publish(sync=now-1000)
        stale = until(lambda x:x['type']=='create')
        assert stale['surfaces']['sneakPeek']['leftSlot']['systemImage'] == 'exclamationmark.triangle.fill'
        publish(state='disabled')
        until(lambda x:x['type']=='dismiss')
        publish(shifts=[dict(id='edited',start=iso(now-100),end=iso(now+600))])
        until(lambda x:x['type']=='create')
        # Corrupt data must dismiss the old timer instead of keeping a phantom shift.
        export.write_text('{broken')
        until(lambda x:x['type']=='dismiss')
        publish()
        until(lambda x:x['type']=='create')
        # Reconnection must restore the active surface with create, not update.
        connection.close()
        connection, _ = sock.accept()
        connection.settimeout(12)
        until(lambda x:x['type']=='create')
        print('PASS: upcoming, start, adjacent shift, stale, disable, edit, corrupt file, reconnect')
    finally:
        if connection: connection.close()
        process.terminate()
        try: process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            process.kill(); process.wait()
        sock.close()
