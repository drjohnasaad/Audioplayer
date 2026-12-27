# Google ML Kit Translate for the Xcode build (the Linux build vendors it in Vendor/MLKit instead).
platform :ios, '16.1'
use_frameworks! :linkage => :static
project 'AudioScribe.xcodeproj'
target 'AudioScribe' do
  pod 'MLKitTranslate', '4.0.0'
end
post_install do |installer|
  installer.pods_project.targets.each do |t|
    t.build_configurations.each do |c|
      c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '16.1'
      c.build_settings['CODE_SIGNING_ALLOWED'] = 'NO'
    end
  end
end
