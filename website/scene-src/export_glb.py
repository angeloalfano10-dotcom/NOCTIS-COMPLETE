# Blender: turns the printed-case STLs and bought-part models into public/models/noctis-v2.glb (1 unit = 10 cm, y up)
import bpy,math,os,glob
from mathutils import Matrix
CASE=os.environ["NCASE"]; EV=os.environ["NPARTS"]   # folders with the assembled case STLs and the bought-part models, each ending in /
SCR=os.environ["NSCREWS"]; OUT=os.environ["NOUT"]
bpy.ops.wm.read_factory_settings(use_empty=True)
def mat(n,c,r,m=0):
    x=bpy.data.materials.new(n); x.use_nodes=True; b=x.node_tree.nodes["Principled BSDF"]; b.inputs["Base Color"].default_value=(*c,1); b.inputs["Roughness"].default_value=r; b.inputs["Metallic"].default_value=m; return x
M={k:mat(k,*v) for k,v in dict(marble=((.8,.79,.77),.55),module=((.9,.9,.9),.5),glass=((.004,.004,.005),.06),pcb=((.02,.13,.07),.45),black=((.015,.015,.017),.4),metal=((.55,.55,.57),.3,1),speaker=((.03,.03,.032),.6)).items()}
def imp(f,name,m,ang=32,ratio=None):
    bpy.ops.wm.stl_import(filepath=f); o=bpy.context.selected_objects[0]; o.name=name; bpy.context.view_layer.objects.active=o
    bpy.ops.object.mode_set(mode='EDIT'); bpy.ops.mesh.select_all(action='SELECT'); bpy.ops.mesh.remove_doubles(threshold=.004); bpy.ops.mesh.dissolve_limited(angle_limit=math.radians(1.2)); bpy.ops.mesh.quads_convert_to_tris(); bpy.ops.object.mode_set(mode='OBJECT')
    if ratio: d=o.modifiers.new('d','DECIMATE'); d.ratio=ratio; bpy.ops.object.modifier_apply(modifier='d')
    bpy.ops.object.shade_smooth_by_angle(angle=math.radians(ang)); o.data.materials.clear(); o.data.materials.append(M[m]); print(name,len(o.data.polygons)); return o
g=lambda p:glob.glob(EV+p)[0]
imp(CASE+"1_Front_Shell.stl","Front","marble"); imp(CASE+"2_Back_Shell.stl","Back","marble")
imp(SCR,"Screws","black"); imp(g("3_*/sb7*"),"Module","module"); imp(g("2_*/12_*"),"Hub","pcb",ratio=.35)
imp(g("2_*/09_*"),"Speaker","speaker"); imp(g("2_*/10a*"),"Usb","black",ratio=.5); imp(g("2_*/08_*"),"Motor","metal"); imp(g("2_*/07_*"),"Light","pcb",ratio=.5); imp(g("2_*/06_*"),"Temp","pcb",ratio=.6)
c,s=math.cos(math.radians(10)),math.sin(math.radians(10))
W=lambda x,d,u:(x,c*d+s*u,-s*d+c*u)
def quad(n,x,u0,u1,d,m):
    pts=[(x,u1),(-x,u1),(-x,u0),(x,u0)]
    me=bpy.data.meshes.new(n); me.from_pydata([W(a,d,b) for a,b in pts],[],[list(range(len(pts)))]); uv=me.uv_layers.new()
    for l,(a,b) in zip(me.loops,pts): uv.data[l.index].uv=((a+x)/(2*x),(b-u0)/(u1-u0))
    o=bpy.data.objects.new(n,me); bpy.context.collection.objects.link(o); me.materials.append(M[m]); return o
# Center the 77.5 mm display in the 83 mm opening for a 2.75 mm black rim.
quad("Glass",43,3.8,89.7,-.05,"glass")
quad("Screen",38.75,8,85.5,-.62,"black")
T=Matrix.Scale(.01,4)@Matrix.Translation((0,-41,1.3))
for o in bpy.data.objects: o.data.transform(T@o.matrix_world); o.matrix_world=Matrix()
bpy.ops.export_scene.gltf(filepath=OUT,export_format='GLB',export_yup=True,export_apply=True,export_texcoords=True,export_normals=True)
