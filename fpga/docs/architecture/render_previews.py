#!/usr/bin/env python3
"""Render SVG previews using system librsvg/cairo; no Python dependencies.
Run after generate_architecture.py. Produces full-size PNG and vector PDF.
"""
from pathlib import Path
import ctypes as C
import ctypes.util
import xml.etree.ElementTree as ET
p=Path(__file__).resolve().parent
r=C.CDLL(ctypes.util.find_library('rsvg-2'))
c=C.CDLL(ctypes.util.find_library('cairo'))
g=C.CDLL(ctypes.util.find_library('gobject-2.0'))
def fn(lib,name,args,restype):
    f=getattr(lib,name);f.argtypes=args;f.restype=restype;return f
new=fn(r,'rsvg_handle_new_from_file',[C.c_char_p,C.c_void_p],C.c_void_p)
render=fn(r,'rsvg_handle_render_cairo',[C.c_void_p,C.c_void_p],C.c_int)
img=fn(c,'cairo_image_surface_create',[C.c_int,C.c_int,C.c_int],C.c_void_p)
pdf=fn(c,'cairo_pdf_surface_create',[C.c_char_p,C.c_double,C.c_double],C.c_void_p)
ctx=fn(c,'cairo_create',[C.c_void_p],C.c_void_p)
write=fn(c,'cairo_surface_write_to_png',[C.c_void_p,C.c_char_p],C.c_int)
finish=fn(c,'cairo_surface_finish',[C.c_void_p],None)
destroy=fn(c,'cairo_destroy',[C.c_void_p],None)
sdestroy=fn(c,'cairo_surface_destroy',[C.c_void_p],None)
unref=fn(g,'g_object_unref',[C.c_void_p],None)
for f in sorted(p.glob('*.svg')):
    root=ET.parse(f).getroot();w=int(root.attrib['width']);h=int(root.attrib['height'])
    handle=new(str(f).encode(),None);assert handle,f
    for ext in ['png','pdf']:
        out=f.with_suffix('.'+ext)
        surface=img(0,w,h) if ext=='png' else pdf(str(out).encode(),w,h)
        cr=ctx(surface);assert render(handle,cr),f
        if ext=='png':assert write(surface,str(out).encode())==0
        finish(surface);destroy(cr);sdestroy(surface)
    unref(handle)
    print(f.name,w,h)
