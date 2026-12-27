import plistlib, shutil, os
# Paths can be overridden with environment variables (see docs/BUILDING.md).
src=os.environ.get('BASE_IPA_DIR','/tmp/ipa')+'/Payload/AudioScribe.app'
app=os.environ.get('BUILD_DIR','/tmp/build')+'/Payload/AudioScribe.app'
model=os.environ.get('DEMUCS_MODEL', os.environ.get('DEMUCS_DIR','/tmp/demucs')+'/creative_apps/DemucsDemo/DemucsDemo/HTDemucs_SourceSeparation_F32.mlpackage')
p=plistlib.load(open(src+'/Info.plist','rb'))
p.update({'MinimumOSVersion':'16.1','CFBundleShortVersionString':'2.12','CFBundleVersion':'14','NSSupportsLiveActivities':True,
 'NSSupportsLiveActivitiesFrequentUpdates':True,'LSApplicationQueriesSchemes':['spotify'],
 'NSSpeechRecognitionUsageDescription':'AudioScribe turns speech and lyrics in your audio into live captions.',
 'CFBundleURLTypes':[{'CFBundleURLName':'com.johnsaad.audioscribe','CFBundleURLSchemes':['audioscribe']}]})
plistlib.dump(p,open(app+'/Info.plist','wb'))
for f in os.listdir(src):
    if f.endswith('.png') or f=='PkgInfo': shutil.copy(src+'/'+f, app+'/'+f)
shutil.copytree(model, app+'/HTDemucs_SourceSeparation_F32.mlpackage')
ext=app+'/PlugIns/AudioScribeWidget.appex'
e={'CFBundleDevelopmentRegion':'en','CFBundleDisplayName':'AudioScribe','CFBundleExecutable':'AudioScribeWidget',
 'CFBundleIdentifier':'com.johnsaad.audioscribe.widget','CFBundleInfoDictionaryVersion':'6.0','CFBundleName':'AudioScribeWidget',
 'CFBundlePackageType':'XPC!','CFBundleShortVersionString':'2.12','CFBundleVersion':'14','MinimumOSVersion':'16.1',
 'CFBundleSupportedPlatforms':['iPhoneOS'],'UIDeviceFamily':[1,2],'DTPlatformName':'iphoneos','DTSDKName':'iphoneos16.5','DTPlatformVersion':'16.5',
 'UIRequiredDeviceCapabilities':['arm64'],'NSExtension':{'NSExtensionPointIdentifier':'com.apple.widgetkit-extension'}}
plistlib.dump(e,open(ext+'/Info.plist','wb'))
shutil.copy(src+'/AppIcon60x60@2x.png', ext+'/IslandIcon.png')
