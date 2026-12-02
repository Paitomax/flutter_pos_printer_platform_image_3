#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint flutter_pos_printer_platform.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'flutter_pos_printer_platform_image_3'
  s.version          = '0.0.1'
  s.summary          = 'A new Flutter plugin project.'
  s.description      = <<-DESC
A new Flutter plugin project.
                       DESC
  s.homepage         = 'http://example.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Your Company' => 'email@example.com' }
  s.source           = { :path => '.' }
  s.source_files = 'Classes/**/*'
  s.public_header_files = 'Classes/**/*.h'
  s.static_framework = true
  s.dependency 'Flutter'
  s.platform = :ios, '9.0'

  # Import all * .a libraries in the Classes folder
  s.frameworks = ["SystemConfiguration", "CoreTelephony","WebKit"]
  # GSDK empacotado como XCFramework: fatia ios-arm64 (device, original) +
  # ios-arm64-simulator (objetos re-emitidos com ld -r p/ carimbo IOSSIMULATOR,
  # necessario porque a lib original so tem arm64 device - ver CHANGELOG).
  # Link direto via xcconfig (apps Flutter expoem o plugin em ios/.symlinks/plugins):
  # o mecanismo vendored_frameworks do CocoaPods nao gerou o script de copia da
  # fatia neste setup, entao LIBRARY_SEARCH_PATHS aponta por SDK direto pro
  # XCFramework e o linker resolve -lGSDK na fatia certa.
  s.user_target_xcconfig = {
    'LIBRARY_SEARCH_PATHS[sdk=iphoneos*]' => '$(inherited) $(SRCROOT)/.symlinks/plugins/flutter_pos_printer_platform_image_3/ios/GSDK.xcframework/ios-arm64',
    'LIBRARY_SEARCH_PATHS[sdk=iphonesimulator*]' => '$(inherited) $(SRCROOT)/.symlinks/plugins/flutter_pos_printer_platform_image_3/ios/GSDK.xcframework/ios-arm64_x86_64-simulator',
    'OTHER_LDFLAGS' => '-lGSDK'
  }

  # Flutter.framework does not contain a i386 slice.
  # s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  # s.swift_version = '5.0'
end
