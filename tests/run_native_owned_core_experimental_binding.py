#!/usr/bin/env python3
"""Disposable Windows native module compile/link/typed binding; no product or model."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT=Path(__file__).resolve().parents[1]
MODULE=ROOT/'native/godot_modules/trenvoq_windows_managed_native'
GODOT_PIN='a13da4feb8d8aefc283c3763d33a2f170a18d541'
SCONS_PIN='4.9.1'
SCSUB_SHA='d3a0daf16ac9a83d9f3ec7bab62e1192ef7f64055e267f7446f0bbd6dde19a8b'
MARK='TRENVOQ_EXPERIMENTAL_NATIVE_BINDING_OK boot_mode={mode} typed=true exact_methods=true no_provider_no_spawn=true no_generation=true no_paths_or_pids=true'

def require(value,message):
    if not value:raise RuntimeError(message)

def run(*cmd,**kwargs):return subprocess.run([str(x) for x in cmd],check=True,**kwargs)
def output(*cmd):return run(*cmd,text=True,stdout=subprocess.PIPE).stdout.strip()

def main():
    ap=argparse.ArgumentParser();ap.add_argument('--godot-source',type=Path,required=True);ap.add_argument('--godot-editor',type=Path,required=True);ap.add_argument('--jobs',type=int,default=4);ap.add_argument('--evidence',type=Path,required=True);args=ap.parse_args()
    require(os.name=='nt' and os.environ.get('GITHUB_ACTIONS')=='true' and os.environ.get('RUNNER_TEMP'),'Dedicated disposable Windows Actions only')
    require(1<=args.jobs<=4,'Bound compiler jobs to 1–4')
    runner=Path(os.environ['RUNNER_TEMP']).resolve(strict=True);src=args.godot_source.resolve(strict=True);editor=args.godot_editor.resolve(strict=True);evidence=args.evidence.resolve(strict=True)
    require(src.is_relative_to(runner) and editor.is_relative_to(runner) and evidence.is_relative_to(runner),'Source/editor/evidence must be within runner temp')
    require(output('git','-C',src,'rev-parse','HEAD')==GODOT_PIN and output('git','-C',src,'status','--porcelain','--untracked-files=all')=='','Pinned engine source must be clean')
    require(output('git','-C',src,'submodule','status')=='','Unexpected engine submodule')
    require(re.fullmatch(r'4\.7\.1\.stable\.official\.(?:'+GODOT_PIN+'|'+GODOT_PIN[:9]+')',output(editor,'--version')),'Unexpected official editor version')
    require(output(sys.executable,'-c','import SCons; print(SCons.__version__)')==SCONS_PIN,'Unexpected SCons version')
    with tempfile.TemporaryDirectory(prefix='tq-native-exp-',dir=runner) as tmp:
        scratch=Path(tmp);modules=scratch/'modules';copy=modules/MODULE.name;shutil.copytree(MODULE,copy)
        scsub=copy/'SCsub';require(hashlib.sha256(scsub.read_bytes()).hexdigest()==SCSUB_SHA,'Unexpected module SCsub')
        exact='env_modules.add_source_files(env.modules_sources, ["register_types.cpp", "release_trust.cpp", "managed_inventory.cpp"])'
        text=scsub.read_text(encoding='utf-8');require(text.count(exact)==1,'Expected single native module source registration')
        replacement='experimental_env = env_modules.Clone()\nexperimental_env.Append(CPPDEFINES=["TRENVOQ_NATIVE_EXPERIMENTAL_CORE_WORKER"])\nexperimental_env.add_source_files(env.modules_sources, ["register_types.cpp", "release_trust.cpp", "managed_inventory.cpp"])'
        scsub.write_text(text.replace(exact,replacement),encoding='utf-8')
        # Only the disposable module copy is changed, not repository source
        # or stable build flags. No app, profile, weights, signing or install.
        require(scsub.read_text(encoding='utf-8').count('TRENVOQ_NATIVE_EXPERIMENTAL_CORE_WORKER')==1,'Unexpected experiment macro count')
        print('TRENVOQ_EXPERIMENTAL_NATIVE_BUILD_BEGIN source='+GODOT_PIN+' scons='+SCONS_PIN+' module_copy_only=true',flush=True)
        run(sys.executable,'-m','SCons','platform=windows','arch=x86_64','target=template_debug','d3d12=no',f'custom_modules={modules}',f'-j{args.jobs}',cwd=src,timeout=3600)
        template=src/'bin/godot.windows.template_debug.x86_64.exe';require(template.is_file() and template.stat().st_size>0,'Expected native linked template missing')
        print('TRENVOQ_EXPERIMENTAL_NATIVE_LINKED_TEMPLATE '+hashlib.sha256(template.read_bytes()).hexdigest(),flush=True)
        project=scratch/'project';install=scratch/'fixture';profile=scratch/'profile';project.mkdir();install.mkdir();profile.mkdir()
        (project/'project.godot').write_text('config_version=5\n[application]\nconfig/name="TQ Experimental Native Fixture"\nrun/main_scene="res://main.tscn"\n[rendering]\nrenderer/rendering_method="gl_compatibility"\n',encoding='utf-8')
        (project/'main.tscn').write_text('[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://probe.gd" id="1"]\n[node name="Probe" type="Node"]\nscript = ExtResource("1")\n',encoding='utf-8')
        shutil.copyfile(ROOT/'tests/fixtures/native_owned_core_experimental_binding_probe.gd',project/'probe.gd')
        (project/'export_presets.cfg').write_text(f'''[preset.0]
name="Fixture"
platform="Windows Desktop"
runnable=true
export_filter="all_resources"
include_filter=""
exclude_filter=""
[preset.0.options]
custom_template/debug="{template.as_posix()}"
custom_template/release=""
debug/export_console_wrapper=0
binary_format/embed_pck=true
binary_format/architecture="x86_64"
application/modify_resources=false
''',encoding='utf-8')
        env=os.environ.copy();env.pop('TRENVOQ_NATIVE_CORE_WORKER_EXPERIMENT',None)
        for key in ('HOME','USERPROFILE','APPDATA','LOCALAPPDATA','XDG_DATA_HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME','XDG_STATE_HOME'):
            directory=profile/key;directory.mkdir();env[key]=str(directory)
        exe=install/'Fixture.exe'
        run(editor,'--headless','--path',project,'--editor','--import','--quit',env=env,timeout=90)
        run(editor,'--headless','--path',project,'--export-debug','Fixture',exe,env=env,timeout=90)
        require(exe.is_file() and {p.name for p in install.iterdir()}=={'Fixture.exe'},'Expected exact embedded single EXE (no installer/DLL/PCK)')
        for mode in (0,1):
            child_env=env.copy();child_env['TRENVOQ_NATIVE_CORE_WORKER_EXPERIMENT']=str(mode)
            log=evidence/f'binding-mode-{mode}.log'
            with subprocess.Popen([str(exe),'--headless','--log-file',str(log)],env=child_env,cwd=install,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL) as child:
                try:code=child.wait(timeout=45)
                except subprocess.TimeoutExpired:child.kill();child.wait();raise
            body=log.read_text(encoding='utf-8',errors='replace') if log.is_file() else ''
            print(body,end='\n');require(code==0 and MARK.format(mode=mode) in body,'Experimental native binding guard failed')
        print('TRENVOQ_EXPERIMENTAL_NATIVE_FULL_BINDING_PASS native_module_linked=true embedded_pck=true boot_modes=2 no_provider_no_spawn=true no_generation=true',flush=True)

if __name__=='__main__':main()
