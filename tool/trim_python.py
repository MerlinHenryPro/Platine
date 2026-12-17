#!/usr/bin/env python3
"""Allège le Python embarqué par youtubedl-android (lib/<abi>/libpython.zip.so).

Retire ce que yt-dlp n'utilise jamais : bibliothèques statiques (.a, dont les 6 Mo de
libquickjs.a), modules de test de CPython, lib2to3, en-têtes C, IDLE/Tkinter.
Les attributs Unix des entrées (liens symboliques, droits) sont conservés :
youtubedl-android les utilise en décompressant l'archive sur le téléphone.

Usage : python3 tool/trim_python.py <libpython.zip.so>...
"""
import os
import re
import sys
import tempfile
import zipfile

USELESS = re.compile(
    r'(\.a$'
    r'|^usr/include/'
    r'|^usr/share/(man|doc|info)/'
    r'|/pkgconfig/'
    r'|/python3\.\d+/(test|idlelib|tkinter|turtledemo|ensurepip|lib2to3|pydoc_data)/'
    r'|/python3\.\d+/config-[^/]*/'
    r'|/lib-dynload/_(test|xxtest)[^/]*\.so$)'
)


def trim(path):
    before = os.path.getsize(path)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)))
    os.close(fd)
    removed = 0
    with zipfile.ZipFile(path) as zin, zipfile.ZipFile(tmp, 'w') as zout:
        zout.comment = zin.comment
        for info in zin.infolist():
            if USELESS.search(info.filename):
                removed += 1
                continue
            # writestr avec le ZipInfo d'origine : garde external_attr (liens, droits)
            # et la méthode de compression de chaque entrée.
            zout.writestr(info, zin.read(info), compress_type=info.compress_type)
    os.replace(tmp, path)
    after = os.path.getsize(path)
    print(f'{path} : {removed} fichiers retirés, {before // 1024} Ko -> {after // 1024} Ko')


if __name__ == '__main__':
    for p in sys.argv[1:]:
        trim(p)
