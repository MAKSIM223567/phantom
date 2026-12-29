"""Generate a standalone Xcode project using only the stock macOS tools."""
from pathlib import Path
import base64, json, os, plistlib, re, subprocess, sys
ios=Path(__file__).resolve().parent
os.chdir(ios.parent)
channel=json.loads((ios/'channel.json').read_text())
version=channel['version']
serial=channel['build']
assert re.fullmatch(r'[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}',version) and isinstance(serial,int) and 57000<=serial<2147483647 and channel['bridge']==1
source=Path('index.html').read_text('utf-8')
def once(body,old,new):
    if body.count(old)!=1: raise ValueError('Check integration point: '+old[:60])
    return body.replace(old,new)
def integrate(app):
    html=source
    anchor='<button id="settingsLoad">Загрузить игру</button>'
    buttons='<button id="iphoneExport">'+('Экспорт' if app else 'Перенести на iPhone')+'</button>'
    if app: buttons+='<button id="iphoneImport">Импорт</button>'
    html=once(html,anchor,anchor+buttons)
    if app:
        # Web-only icons and manifest duplicate the native app icon. Keep them on Pages.
        html,n=re.subn(r'<link rel="(?:apple-touch-icon|icon)"[^>]+>', '', html)
        assert n==2
        manifest=html.index(' const m={"name":"PHANTOM 5.6.22"')
        html=html[:manifest]+html[html.index('})();</script>',manifest):]
        k="const SAVEKEY='world-requiem-2d-v1';"
        html=once(html,k,k+'\n'+(ios/'save.js').read_text('utf-8')+'\n')
        html=once(html,'if(settings.vibration&&navigator.vibrate)try{navigator.vibrate(n)}catch{}',"if(settings.vibration&&n>0)postNative('haptic')")
        html=once(html,"primeSceneAssets().catch(","connectPhone();primeSceneAssets().catch(")
        html=once(html,'<meta charset="utf-8">','''<meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src data: blob:; media-src data: blob:; font-src data:; connect-src 'none'; base-uri 'none'; object-src 'none'; form-action 'none'">''')
        html=once(html,'<title>PHANTOM 5.6.22</title>',f'<meta name="phantom-game" content="1/{serial}/{version}"><title>PHANTOM iOS {version}</title>')
        html=once(html,'</head>', '<style>'+(ios/'updates.css').read_text('utf-8')+'</style></head>')
        html=once(html,'<div id="slotPanel"',(ios/'updates.html').read_text('utf-8').replace('GAME_VERSION',version)+'<div id="slotPanel"')
        html=once(html,'function connectPhone(){',(ios/'updates.js').read_text('utf-8')+'\nfunction connectPhone(){\n phoneUpdates();')
        html=once(html,'>⚙</button><button type="button" id="pauseHome"','>⚙<span id="patchHint" hidden></span></button><button type="button" id="pauseHome"')
        html=once(html,'function openSettings(){',"function openSettings(){postNative('info');")
        html=once(html,"postNative('ready',{count:Object.keys(kinds).length})",f"""const announce=()=>postNative('ready',{{build:{serial},bridge:1,count:Object.keys(kinds).length}});
 if(window.webkit.messageHandlers.phantom && typeof requestAnimationFrame==='function'){{
   requestAnimationFrame(()=>requestAnimationFrame(()=>setTimeout(announce,350)))
 }}else announce()""")
        html=once(html,'v5.6.22','iOS · '+version)
        assert 'src="http' not in html and 'href="http' not in html
    else:
        html=html.replace('5.6.22',version)
        html=once(html,'primeSceneAssets().catch(', (ios/'export.js').read_text('utf-8')+'\nprimeSceneAssets().catch(')
    return html
if '--exporter' in sys.argv:
    Path('migration').mkdir(exist_ok=True)
    Path('migration/index.html').write_text(integrate(False),encoding='utf-8')
    sys.exit(0)
out=Path('iPhone')
game=out/'Game'
assets=out/'Assets.xcassets'/'AppIcon.appiconset'
project=out/'PHANTOM.xcodeproj'
for p in (game,assets,project):p.mkdir(exist_ok=True,parents=True)
payload=integrate(True).encode('utf-8')
(game/'index.html').write_bytes(payload)
import hashlib
manifest={**channel, 'sha256':hashlib.sha256(payload).hexdigest(),'bytes':len(payload)}
(out/'stable.json').write_text(json.dumps(manifest,separators=(',',':'))+'\n')
print(manifest)
(out/'Phantom.swift').write_bytes((ios/'Phantom.swift').read_bytes()+b'\n'+(ios/'Updater.swift').read_bytes())
icon=base64.b64decode(re.search(r'"src":"data:image/png;base64,([A-Za-z0-9+/=]+)","sizes":"512x512"',source)[1])
assert icon[:4]==b'\x89PNG' and icon[25]==2
(out/'original.png').write_bytes(icon)
if sys.platform=='darwin':
    subprocess.run(['sips','-z','1024','1024',str(out/'original.png'),'--out',str(assets/'Icon.png')],check=True)
else:
    subprocess.run(['convert',str(out/'original.png'),'-resize','1024x1024','PNG24:'+str(assets/'Icon.png')],check=True)
info={'author':'xcode','version':1}
(assets.parent/'Contents.json').write_text(json.dumps({'info':info}))
(assets/'Contents.json').write_text(json.dumps({'info':info,'images':[{'idiom':'universal','platform':'ios','size':'1024x1024','filename':'Icon.png'}]}))
plist=dict(CFBundleExecutable='$(EXECUTABLE_NAME)',CFBundleDevelopmentRegion='ru',CFBundleDisplayName='PHANTOM',
    CFBundleIdentifier='$(PRODUCT_BUNDLE_IDENTIFIER)', CFBundleInfoDictionaryVersion='6.0',CFBundleName='$(PRODUCT_NAME)',
    CFBundlePackageType='APPL',CFBundleShortVersionString=version,CFBundleVersion=str(serial+int(os.environ.get('GITHUB_RUN_NUMBER','1'))),PHGameBuild=serial,
    LSRequiresIPhoneOS=True,UIRequiredDeviceCapabilities=['arm64'],UIRequiresFullScreen=True,UIStatusBarHidden=True,
    UIViewControllerBasedStatusBarAppearance=True,UILaunchScreen={},UIApplicationSceneManifest={'UIApplicationSupportsMultipleScenes':False},
    UISupportedInterfaceOrientations=['UIInterfaceOrientationLandscapeRight','UIInterfaceOrientationLandscapeLeft'])
(out/'Info.plist').write_bytes(plistlib.dumps(plist))
(out/'PrivacyInfo.xcprivacy').write_bytes(plistlib.dumps(dict(NSPrivacyTracking=False,NSPrivacyTrackingDomains=[],NSPrivacyCollectedDataTypes=[],NSPrivacyAccessedAPITypes=[dict(NSPrivacyAccessedAPIType='NSPrivacyAccessedAPICategorySystemBootTime',NSPrivacyAccessedAPITypeReasons=['35F9.1'])])))
# No package manager, external SDK or signing identity is required to generate the project.
pbx="""// !$*UTF8*$!
{
 archiveVersion = 1;
 classes = {};
 objectVersion = 56;
 objects = {
 @01 = {isa = PBXProject; buildConfigurationList = @02; compatibilityVersion = "Xcode 14.0"; developmentRegion = ru; knownRegions = (ru,Base,); mainGroup = @03; productRefGroup = @04; projectDirPath = ""; projectRoot = ""; targets = (@05,); };
 @02 = {isa = XCConfigurationList; buildConfigurations = (@06,@07,); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;};
 @03 = {isa = PBXGroup; children = (@10,@11,@12,@13,@14,@04,); sourceTree = "<group>"; };
 @04 = {isa = PBXGroup; children = (@08,); name = Products; sourceTree = "<group>"; };
 @05 = {isa = PBXNativeTarget; buildConfigurationList = @09; buildPhases = (@30,@31,@32,); buildRules = (); dependencies = (); name = PHANTOM; productName = PHANTOM; productReference = @08; productType = "com.apple.product-type.application"; };
 @06 = {isa = XCBuildConfiguration; name = Debug; buildSettings = { SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 16.0; SWIFT_OPTIMIZATION_LEVEL = "-Onone"; }; };
 @07 = {isa = XCBuildConfiguration; name = Release; buildSettings = { SDKROOT = iphoneos; IPHONEOS_DEPLOYMENT_TARGET = 16.0; SWIFT_OPTIMIZATION_LEVEL = "-O"; }; };
 @08 = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = PHANTOM.app; sourceTree = BUILT_PRODUCTS_DIR; };
 @09 = {isa = XCConfigurationList; buildConfigurations = (@40,@41,); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; };
 @10 = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = Phantom.swift; sourceTree = "<group>"; };
 @11 = {isa = PBXFileReference; lastKnownFileType = folder; path = Game; sourceTree = "<group>"; };
 @12 = {isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>"; };
 @13 = {isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; };
 @14 = {isa = PBXFileReference; lastKnownFileType = text.xml; path = PrivacyInfo.xcprivacy; sourceTree = "<group>"; };
 @20 = {isa = PBXBuildFile; fileRef = @10;};
 @21 = {isa = PBXBuildFile; fileRef = @11;};
 @22 = {isa = PBXBuildFile; fileRef = @12;};
 @24 = {isa = PBXBuildFile; fileRef = @14;};
 @30 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (@20,); runOnlyForDeploymentPostprocessing = 0; };
 @31 = {isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0; };
 @32 = {isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (@21,@22,@24,); runOnlyForDeploymentPostprocessing = 0; };
 @40 = {isa = XCBuildConfiguration; name = Debug; buildSettings = { SETTINGS }; };
 @41 = {isa = XCBuildConfiguration; name = Release; buildSettings = { SETTINGS }; };
 };
 rootObject = @01;
}
"""
options='''PRODUCT_NAME = PHANTOM; PRODUCT_BUNDLE_IDENTIFIER = io.github.maksim223567.phantom; SWIFT_VERSION = 5.0; TARGETED_DEVICE_FAMILY = 1; INFOPLIST_FILE = Info.plist; GENERATE_INFOPLIST_FILE = NO; ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; CODE_SIGN_STYLE = Automatic; CLANG_ENABLE_MODULES = YES; LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";'''
(project/'project.pbxproj').write_text(re.sub(r'@(\d\d)',r'AAA0000000000000000000\1',pbx.replace('SETTINGS',options)))
print('Prepared',project)
