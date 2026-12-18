"""Blender 5.2. Ejecutar desde la raíz con blender -b --factory-startup -t 6 -P demo/escena.py -- 1"""
import bpy as b, math as m, os, sys
from mathutils import Vector
from pathlib import Path
out=Path.cwd()/'demo'
cache=Path.cwd()/'tmp'/'frames'
cache.mkdir(exist_ok=True,parents=True)
v=int(sys.argv[-1])
b.ops.wm.read_factory_settings(use_empty=True)
sc=b.context.scene
sc.render.engine='CYCLES'
sc.cycles.samples=4
sc.cycles.max_bounces=2
sc.cycles.use_denoising=True
sc.render.resolution_x=960
sc.render.resolution_y=540
sc.render.resolution_percentage=100
sc.render.fps=24
sc.frame_start=1
sc.frame_end=72
sc.render.image_settings.file_format='PNG'
sc.render.image_settings.color_mode='RGB'
sc.render.image_settings.compression=15
sc.view_settings.view_transform='AgX'
sc.world=b.data.worlds.new("Estudio")
sc.world.color=(0.11,0.12,0.14)
def mat(n,c,rough=.3,emit=False):
 a=b.data.materials.new(n);a.use_nodes=True
 p=a.node_tree.nodes.get('Principled BSDF')
 p.inputs['Base Color'].default_value=(*c,1)
 p.inputs['Roughness'].default_value=rough
 if rough==1:p.inputs['Specular IOR Level'].default_value=0
 if emit:
  p.inputs['Base Color'].default_value=(0,0,0,1)
  p.inputs['Specular IOR Level'].default_value=0
  p.inputs['Emission Color'].default_value=(*c,1)
  p.inputs['Emission Strength'].default_value=1.6
 else:
  p.inputs['Coat Weight'].default_value=.35 if rough<1 else 0.0
 return a
red=mat('Bermellón',(.81,.036,.009)); shell=mat('Marfil',(.97,.82,.59))
dark=mat('Grafito',(.012,.024,.027));ocean=mat('Agua',(.02,.24,.25))
typeface=mat('Letras',(.96,.91,.75),emit=True)
b.ops.object.camera_add(location=(0,-16,0),rotation=(m.pi/2,0,0))
cam=b.context.object;sc.camera=cam;cam.data.type='ORTHO';cam.data.ortho_scale=10
def light(pos,power,size,col,target=(1.9,0,0)):
 d=b.data.lights.new('Softbox','AREA');d.energy=power;d.shape='RECTANGLE';d.size=size;d.size_y=size*2.7;d.color=col
 ob=b.data.objects.new('Softbox',d);sc.collection.objects.link(ob);ob.location=pos;ob.rotation_euler=(Vector(target)-ob.location).to_track_quat('-Z','Y').to_euler()
light((-2,-5,4),490,2.4,(1,.79,.60))
light((5,1.9,3),720,1.6,(.47,.84,1))
light((3,-3,-4),220,2,(1,.45,.28))
b.ops.mesh.primitive_plane_add(size=24,location=(0,3,0),rotation=(m.pi/2,0,0))
back=b.context.object;back.name='Fondo';back.data.materials.append(mat('Atlántico',(.011,.05,.058),1))
def empty(n,parent=None):
 o=b.data.objects.new(n,None);sc.collection.objects.link(o);o.parent=parent;return o
pose=empty('Encuadre');pose.location=(1.92,0,.06);pose.rotation_euler=(.16,.52,0)
board=empty('Tabla',pose)
def mesh(n,verts,faces,mats):
 data=b.data.meshes.new(n);data.from_pydata(verts,[],faces);data.update()
 ob=b.data.objects.new(n,data);sc.collection.objects.link(ob);ob.parent=board
 for a in mats:data.materials.append(a)
 for p in data.polygons:p.use_smooth=True
 return ob
N=96;verts=[];faces=[];idx=[]
def rocker(t):return -.33*t**6-.075*t*t
for j in range(129):
 t=(j-64)/64;rad=max(.00001,1-abs(t)**2.1)**(.72 if t>0 else .44)
 for i in range(N):
  a=i*m.tau/N
  x=.709*rad*m.cos(a)
  y=.112*(rad**.57)*m.sin(a)+rocker(t)
  verts.append((x,y,t*2.65))
  if j:
   k=(j-1)*N+i;l=(j-1)*N+(i+1)%N
   faces.append((k,l,l+N,k+N))
   band=t
   idx.append(1 if .35<band<.48 or .27<band<.30 or .52<band<.56 else 2 if .30<=band<=.35 else 3 if .48<=band<=.52 else 0)
ob=mesh('Longboard',verts,faces,[red,shell,dark,ocean])
for p,i in zip(ob.data.polygons,idx):p.material_index=i
for q in [-1,0,1]:
 x=.295*q;z=-1.52 if q else -1.92; h=.34 if q else .54
 y=rocker(z/2.65)+.04
 profile=[(-.25,0),(.29,0),(.20,.33),(.04,.67),(-.19,.96),(-.35,1),(-.26,.72),(-.205,.34)]
 vs=[(x+side*.025+q*.087*j,y+h*j,z+i) for side in (-1,1) for i,j in profile]
 faces=[list(range(8)),list(reversed(range(8,16)))]+[(i,i+8,8+(i+1)%8,(i+1)%8) for i in range(8)]
 fin=mesh('Quilla',vs,faces,[dark if q else shell])
 mod=fin.modifiers.new('Bordes','BEVEL');mod.width=.02;mod.segments=3
def label(text,x,z,width,name):
 d=b.data.curves.new(name,'FONT');d.body=text;d.align_y='CENTER';d.space_character=1.03
 o=b.data.objects.new(name,d);sc.collection.objects.link(o);o.rotation_euler=(m.pi/2,0,0);o.location=(x,0,z)
 o.data.materials.append(typeface);b.context.view_layer.update();o.scale=(width/o.dimensions.x,)*3
 return o
label('MAREA',-4.25,.58,4.0,'Título')
label('BAJA',-4.25,-.50,2.87,'Título 2')
label('C O S T A    A T L Á N T I C A     /     0 1',-4.19,-1.47,2.82,'Serie')
for frame in (1,73):
 board.rotation_euler.z=m.radians(-24)+(frame-1)/72*m.tau/(2 if v==2 else 1)
 board.keyframe_insert(data_path='rotation_euler',index=2,frame=frame)
for layer in board.animation_data.action.layers:
 for strip in layer.strips:
  for bag in strip.channelbags:
   for curve in bag.fcurves:
    for pt in curve.keyframe_points:pt.interpolation='LINEAR'
sc.frame_set(1)
sc.render.filepath='//render/v%d-'%v
if v:b.ops.wm.save_as_mainfile(filepath=str(out/f'v{v}.blend'),compress=True)
for f in (range(1,73) if v else [1,37]):
 sc.frame_set(f)
 # La primera mitad del giro original también forma parte de la versión lenta.
 path=cache/('%03d.png'%((f-1)*(1 if v==2 else 2)))
 if path.exists() and v==2:continue
 sc.render.filepath=str(path)
 b.ops.render.render(write_still=True)
