import plistlib, shutil, os
# Paths can be overridden with environment variables (see docs/BUILDING.md).
here=os.path.dirname(os.path.abspath(__file__))
_base=os.environ.get('BASE_IPA_DIR','/tmp/ipa')+'/Payload/'
# the base IPA may be an older AudioScribe build or a Melodia one
src=_base+('Melodia.app' if os.path.isdir(_base+'Melodia.app') else 'AudioScribe.app')
app=os.environ.get('BUILD_DIR','/tmp/build')+'/Payload/Melodia.app'
model=os.environ.get('DEMUCS_MODEL', os.environ.get('DEMUCS_DIR','/tmp/demucs')+'/creative_apps/DemucsDemo/DemucsDemo/HTDemucs_SourceSeparation_F32.mlpackage')
VERSION, BUILD = '3.0.5', '20'
NAME = 'Melodia'
icons=os.path.join(here,'Resources','AppIcon')
p=plistlib.load(open(src+'/Info.plist','rb'))
p.update({'MinimumOSVersion':'16.1','CFBundleExecutable':'Melodia','CFBundleShortVersionString':VERSION,'CFBundleVersion':BUILD,
 'CFBundleDisplayName':NAME,'CFBundleName':NAME,
 'NSSupportsLiveActivities':True,'NSSupportsLiveActivitiesFrequentUpdates':True,'LSApplicationQueriesSchemes':['spotify'],
 'NSSpeechRecognitionUsageDescription':'Melodia turns speech and lyrics in your audio into live captions, checks your words in Sing Along, and hears the questions you ask an episode.',
 'NSAppleMusicUsageDescription':'Melodia scans the songs saved on your iPhone so it can play and transcribe them.',
 'NSMicrophoneUsageDescription':'Melodia uses the microphone to record voice notes, to hear you in Sing Along, and to hear your questions in Ask this episode.',
 'UIBackgroundModes':['audio'],'UIFileSharingEnabled':True,'LSSupportsOpeningDocumentsInPlace':True,
 'CFBundleURLTypes':[{'CFBundleURLName':'com.johnsaad.audioscribe','CFBundleURLSchemes':['audioscribe','melodia']}],
 # Loose PNG icons (no asset catalog compiler on Linux); no CFBundleIconName so iOS uses these files.
 'CFBundleIcons':{'CFBundlePrimaryIcon':{'CFBundleIconFiles':['AppIcon20x20','AppIcon29x29','AppIcon40x40','AppIcon60x60']}},
 'CFBundleIcons~ipad':{'CFBundlePrimaryIcon':{'CFBundleIconFiles':['AppIcon20x20','AppIcon29x29','AppIcon40x40','AppIcon60x60','AppIcon76x76','AppIcon83.5x83.5']}},
 'UTExportedTypeDeclarations':[{'UTTypeIdentifier':'com.johnsaad.melodia.package','UTTypeDescription':'Melodia Song Package',
   'UTTypeConformsTo':['public.data','public.archive'],'UTTypeTagSpecification':{'public.filename-extension':['melodia']}},
   {'UTTypeIdentifier':'com.johnsaad.audioscribe.package','UTTypeDescription':'Melodia Song Package (older)',
   'UTTypeConformsTo':['public.data','public.archive'],'UTTypeTagSpecification':{'public.filename-extension':['audioscribe']}}],
 'CFBundleDocumentTypes':[
   {'CFBundleTypeName':'Audio','CFBundleTypeRole':'Viewer','LSHandlerRank':'Alternate','LSItemContentTypes':['public.audio']},
   {'CFBundleTypeName':'Melodia Song Package','CFBundleTypeRole':'Editor','LSHandlerRank':'Owner','LSItemContentTypes':['com.johnsaad.melodia.package','com.johnsaad.audioscribe.package']},
   {'CFBundleTypeName':'PDF Document','CFBundleTypeRole':'Viewer','LSHandlerRank':'Alternate','LSItemContentTypes':['com.adobe.pdf']},
   {'CFBundleTypeName':'Video','CFBundleTypeRole':'Viewer','LSHandlerRank':'Alternate','LSItemContentTypes':['public.movie','public.mpeg-4','com.apple.quicktime-movie','com.apple.m4v-video']}]})
p.pop('CFBundleIconName',None)
plistlib.dump(p,open(app+'/Info.plist','wb'))
for f in os.listdir(src):
    if f=='PkgInfo': shutil.copy(src+'/'+f, app+'/'+f)
for f in os.listdir(icons):
    if f.endswith('.png') and f != 'AppIcon1024.png': shutil.copy(os.path.join(icons,f), app+'/'+f)
shutil.copytree(model, app+'/HTDemucs_SourceSeparation_F32.mlpackage')
ext=app+'/PlugIns/MelodiaWidget.appex'
e={'CFBundleDevelopmentRegion':'en','CFBundleDisplayName':NAME,'CFBundleExecutable':'MelodiaWidget',
 'CFBundleIdentifier':'com.johnsaad.audioscribe.widget','CFBundleInfoDictionaryVersion':'6.0','CFBundleName':'MelodiaWidget',
 'CFBundlePackageType':'XPC!','CFBundleShortVersionString':VERSION,'CFBundleVersion':BUILD,'MinimumOSVersion':'16.1',
 'CFBundleSupportedPlatforms':['iPhoneOS'],'UIDeviceFamily':[1,2],'DTPlatformName':'iphoneos','DTSDKName':'iphoneos16.5','DTPlatformVersion':'16.5',
 'UIRequiredDeviceCapabilities':['arm64'],'NSExtension':{'NSExtensionPointIdentifier':'com.apple.widgetkit-extension'}}
plistlib.dump(e,open(ext+'/Info.plist','wb'))
shutil.copy(os.path.join(icons,'AppIcon60x60@2x.png'), ext+'/IslandIcon.png')
