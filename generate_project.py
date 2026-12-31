#!/usr/bin/env python3
"""Generate the dependency-free TalonShot iOS Xcode project (App + ReplayKit Broadcast Upload Extension + Unit Tests)."""
from pathlib import Path
import hashlib
import json
import subprocess

ROOT = Path(__file__).resolve().parent
PROJECT = ROOT / 'TalonShot.xcodeproj'
DEFAULT_TEAM = 'NYHN8JPMPT'
APP_BUNDLE_ID = 'com.dzg.apple.talon-shot.hx'
EXT_BUNDLE_ID = f'{APP_BUNDLE_ID}.BroadcastUpload'
TEST_BUNDLE_ID = f'{APP_BUNDLE_ID}.tests'

objects = {}


def existing_signing_settings():
    """Preserve any manual team/bundle overrides if project.pbxproj already exists."""
    path = PROJECT / 'project.pbxproj'
    if not path.exists():
        return {}
    document = json.loads(subprocess.check_output(['plutil', '-convert', 'json', '-o', '-', str(path)]))
    old = document['objects']
    result = {}
    for node in old.values():
        if node['isa'] not in ('PBXProject', 'PBXNativeTarget'):
            continue
        name = 'project' if node['isa'] == 'PBXProject' else node['name']
        for ref in old[node['buildConfigurationList']]['buildConfigurations']:
            config = old[ref]
            result[name, config['name']] = {
                k: v for k, v in config['buildSettings'].items()
                if k in ('DEVELOPMENT_TEAM', 'PRODUCT_BUNDLE_IDENTIFIER')
            }
    return result


signing_settings = existing_signing_settings()


def uid(name: str) -> str:
    return hashlib.sha1(name.encode()).hexdigest()[:24].upper()


def add(name: str, value: dict) -> str:
    key = uid(name)
    objects[key] = value
    return key


def quote(value) -> str:
    return json.dumps(str(value), ensure_ascii=False)


def encode(value, depth: int = 0) -> str:
    pad = '\t' * depth
    if isinstance(value, dict):
        return '{\n' + ''.join(f'{pad}\t{quote(k)} = {encode(v, depth + 1)};\n' for k, v in value.items()) + pad + '}'
    if isinstance(value, list):
        return '(' + ', '.join(encode(x, depth) for x in value) + ')'
    return quote(value)


shared_sources = [
    'SharedScrollSession.swift',
]

app_sources = [
    'TalonShotApp.swift',
    'Theme/TalonTheme.swift',
    'Models/ShotModels.swift',
    'Models/ScreenshotAsset.swift',
    'Engines/ImageUtilities.swift',
    'Engines/StitchEngine.swift',
    'Engines/VideoScrollStitchEngine.swift',
    'Engines/WebpageCaptureEngine.swift',
    'Engines/PrivacyRedactionEngine.swift',
    'Engines/AnnotationRenderer.swift',
    'Engines/MockupRenderer.swift',
    'Engines/PhotoLibraryService.swift',
    'Stores/TalonShotStore.swift',
    'Views/RootTabView.swift',
    'Views/StitchWorkspaceView.swift',
    'Views/SeamAdjusterView.swift',
    'Views/LiveScrollCaptureSheet.swift',
    'Views/StudioEditorView.swift',
    'Views/WebpageCaptureView.swift',
    'Views/ScreenshotVaultView.swift',
]

ext_sources = [
    'SampleHandler.swift',
]

test_sources = [
    'TalonShotTests.swift',
]

shared_refs = [
    add('shared:' + p, dict(isa='PBXFileReference', lastKnownFileType='sourcecode.swift', path=p, sourceTree='<group>'))
    for p in shared_sources
]
app_refs = [
    add('app:' + p, dict(isa='PBXFileReference', lastKnownFileType='sourcecode.swift', path=p, sourceTree='<group>'))
    for p in app_sources
]
app_assets = add('app:assets', dict(isa='PBXFileReference', lastKnownFileType='folder.assetcatalog', path='Assets.xcassets', sourceTree='<group>'))
app_entitlements = add('app:entitlements', dict(isa='PBXFileReference', lastKnownFileType='text.plist.entitlements', path='TalonShot.entitlements', sourceTree='<group>'))

ext_refs = [
    add('ext:' + p, dict(isa='PBXFileReference', lastKnownFileType='sourcecode.swift', path=p, sourceTree='<group>'))
    for p in ext_sources
]
ext_plist = add('ext:plist', dict(isa='PBXFileReference', lastKnownFileType='text.plist.xml', path='Info.plist', sourceTree='<group>'))
ext_entitlements = add('ext:entitlements', dict(isa='PBXFileReference', lastKnownFileType='text.plist.entitlements', path='TalonShotBroadcastUpload.entitlements', sourceTree='<group>'))

test_refs = [
    add('test:' + p, dict(isa='PBXFileReference', lastKnownFileType='sourcecode.swift', path=p, sourceTree='<group>'))
    for p in test_sources
]

shared_group = add('group:shared', dict(isa='PBXGroup', children=shared_refs, path='Shared', sourceTree='<group>'))
app_group = add('group:app', dict(isa='PBXGroup', children=app_refs + [app_assets, app_entitlements], path='TalonShot', sourceTree='<group>'))
ext_group = add('group:ext', dict(isa='PBXGroup', children=ext_refs + [ext_plist, ext_entitlements], path='TalonShotBroadcastUpload', sourceTree='<group>'))
test_group = add('group:tests', dict(isa='PBXGroup', children=test_refs, path='TalonShotTests', sourceTree='<group>'))

# Product file references
app_product = add('product:TalonShot', dict(isa='PBXFileReference', explicitFileType='wrapper.application', includeInIndex='0', path='TalonShot.app', sourceTree='BUILT_PRODUCTS_DIR'))
ext_product = add('product:TalonShotBroadcastUpload', dict(isa='PBXFileReference', explicitFileType='wrapper.app-extension', includeInIndex='0', path='TalonShotBroadcastUpload.appex', sourceTree='BUILT_PRODUCTS_DIR'))
test_product = add('product:TalonShotTests', dict(isa='PBXFileReference', explicitFileType='wrapper.cfbundle', includeInIndex='0', path='TalonShotTests.xctest', sourceTree='BUILT_PRODUCTS_DIR'))

base_settings = dict(
    CLANG_ENABLE_MODULES='YES',
    SDKROOT='iphoneos',
    IPHONEOS_DEPLOYMENT_TARGET='17.0',
    SWIFT_VERSION='5.0',
    SWIFT_DEFAULT_ACTOR_ISOLATION='MainActor',
    SWIFT_APPROACHABLE_CONCURRENCY='YES',
    SWIFT_EMIT_LOC_STRINGS='YES',
    CODE_SIGN_STYLE='Automatic',
    DEVELOPMENT_TEAM=DEFAULT_TEAM,
    TARGETED_DEVICE_FAMILY='1,2',
    SUPPORTED_PLATFORMS='iphoneos iphonesimulator',
    SUPPORTS_MACCATALYST='NO',
    ENABLE_USER_SCRIPT_SANDBOXING='YES',
)


def config_list(name: str, settings: dict) -> str:
    configs = []
    for mode in ('Debug', 'Release'):
        values = dict(settings)
        values.update(signing_settings.get((name, mode), {}))
        if mode == 'Debug':
            values.update(
                SWIFT_OPTIMIZATION_LEVEL='-Onone',
                SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG $(inherited)',
                ENABLE_TESTABILITY='YES',
                DEBUG_INFORMATION_FORMAT='dwarf',
                ONLY_ACTIVE_ARCH='YES',
            )
        else:
            values.update(
                SWIFT_OPTIMIZATION_LEVEL='-O',
                SWIFT_COMPILATION_MODE='wholemodule',
                DEBUG_INFORMATION_FORMAT='dwarf-with-dsym',
            )
        configs.append(add(f'{name}:{mode}', dict(isa='XCBuildConfiguration', buildSettings=values, name=mode)))
    return add(f'{name}:configs', dict(isa='XCConfigurationList', buildConfigurations=configs, defaultConfigurationIsVisible='0', defaultConfigurationName='Release'))


# 1. Broadcast Upload Extension Target
ext_sources_phase = add('phase:ext:sources', dict(
    isa='PBXSourcesBuildPhase',
    buildActionMask='2147483647',
    files=[add(f'bf:ext:{r}', dict(isa='PBXBuildFile', fileRef=r)) for r in (ext_refs + shared_refs)],
    runOnlyForDeploymentPostprocessing='0',
))
ext_frameworks_phase = add('phase:ext:frameworks', dict(isa='PBXFrameworksBuildPhase', buildActionMask='2147483647', files=[], runOnlyForDeploymentPostprocessing='0'))
ext_resources_phase = add('phase:ext:resources', dict(isa='PBXResourcesBuildPhase', buildActionMask='2147483647', files=[], runOnlyForDeploymentPostprocessing='0'))

ext_settings = dict(
    PRODUCT_NAME='$(TARGET_NAME)',
    PRODUCT_BUNDLE_IDENTIFIER=EXT_BUNDLE_ID,
    DEVELOPMENT_TEAM=DEFAULT_TEAM,
    CODE_SIGN_STYLE='Automatic',
    CODE_SIGN_ENTITLEMENTS='TalonShotBroadcastUpload/TalonShotBroadcastUpload.entitlements',
    INFOPLIST_FILE='TalonShotBroadcastUpload/Info.plist',
    GENERATE_INFOPLIST_FILE='NO',
    MARKETING_VERSION='1.0',
    CURRENT_PROJECT_VERSION='1',
    SKIP_INSTALL='YES',
    APPLICATION_EXTENSION_API_ONLY='YES',
    LD_RUNPATH_SEARCH_PATHS='$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks',
)
ext_target = add('target:TalonShotBroadcastUpload', dict(
    isa='PBXNativeTarget',
    buildConfigurationList=config_list('TalonShotBroadcastUpload', ext_settings),
    buildPhases=[ext_sources_phase, ext_frameworks_phase, ext_resources_phase],
    buildRules=[],
    dependencies=[],
    name='TalonShotBroadcastUpload',
    productName='TalonShotBroadcastUpload',
    productReference=ext_product,
    productType='com.apple.product-type.app-extension',
))

# 2. Main iOS App Target (embeds Broadcast Upload Extension)
app_sources_phase = add('phase:app:sources', dict(
    isa='PBXSourcesBuildPhase',
    buildActionMask='2147483647',
    files=[add(f'bf:app:{r}', dict(isa='PBXBuildFile', fileRef=r)) for r in (app_refs + shared_refs)],
    runOnlyForDeploymentPostprocessing='0',
))
app_frameworks_phase = add('phase:app:frameworks', dict(isa='PBXFrameworksBuildPhase', buildActionMask='2147483647', files=[], runOnlyForDeploymentPostprocessing='0'))
app_resources_phase = add('phase:app:resources', dict(
    isa='PBXResourcesBuildPhase',
    buildActionMask='2147483647',
    files=[add('bf:app:assets', dict(isa='PBXBuildFile', fileRef=app_assets))],
    runOnlyForDeploymentPostprocessing='0',
))
embed_ext_file = add('bf:app:embed_ext', dict(
    isa='PBXBuildFile',
    fileRef=ext_product,
    settings=dict(ATTRIBUTES=['RemoveHeadersOnCopy']),
))
app_embed_phase = add('phase:app:embed_extensions', dict(
    isa='PBXCopyFilesBuildPhase',
    buildActionMask='2147483647',
    dstPath='',
    dstSubfolderSpec='13',  # PlugIns
    files=[embed_ext_file],
    name='Embed Foundation Extensions',
    runOnlyForDeploymentPostprocessing='0',
))

ext_proxy = add('proxy:ext', dict(
    isa='PBXContainerItemProxy',
    containerPortal=uid('project'),
    proxyType='1',
    remoteGlobalIDString=ext_target,
    remoteInfo='TalonShotBroadcastUpload',
))
app_dep_ext = add('dep:app:ext', dict(
    isa='PBXTargetDependency',
    target=ext_target,
    targetProxy=ext_proxy,
))

app_settings = dict(
    PRODUCT_NAME='$(TARGET_NAME)',
    PRODUCT_BUNDLE_IDENTIFIER=APP_BUNDLE_ID,
    DEVELOPMENT_TEAM=DEFAULT_TEAM,
    CODE_SIGN_STYLE='Automatic',
    CODE_SIGN_ENTITLEMENTS='TalonShot/TalonShot.entitlements',
    ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',
    ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME='AccentColor',
    GENERATE_INFOPLIST_FILE='YES',
    INFOPLIST_KEY_CFBundleDisplayName='TalonShot',
    INFOPLIST_KEY_UIApplicationSceneManifest_Generation='YES',
    INFOPLIST_KEY_UILaunchScreen_Generation='YES',
    INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone='UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight',
    INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad='UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight',
    INFOPLIST_KEY_NSPhotoLibraryUsageDescription='TalonShot 需要读取相册中的截图与录屏，以自动拼成长图、识别文字和清理原图。',
    INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription='TalonShot 需要将生成的无损长截图、打码和美化图片保存到你的系统相册。',
    MARKETING_VERSION='1.0',
    CURRENT_PROJECT_VERSION='1',
    LD_RUNPATH_SEARCH_PATHS='$(inherited) @executable_path/Frameworks',
)
app_target = add('target:TalonShot', dict(
    isa='PBXNativeTarget',
    buildConfigurationList=config_list('TalonShot', app_settings),
    buildPhases=[app_sources_phase, app_frameworks_phase, app_resources_phase, app_embed_phase],
    buildRules=[],
    dependencies=[app_dep_ext],
    name='TalonShot',
    productName='TalonShot',
    productReference=app_product,
    productType='com.apple.product-type.application',
))

# 3. Unit Tests Target
test_sources_phase = add('phase:test:sources', dict(
    isa='PBXSourcesBuildPhase',
    buildActionMask='2147483647',
    files=[add(f'bf:test:{r}', dict(isa='PBXBuildFile', fileRef=r)) for r in test_refs],
    runOnlyForDeploymentPostprocessing='0',
))
test_frameworks_phase = add('phase:test:frameworks', dict(isa='PBXFrameworksBuildPhase', buildActionMask='2147483647', files=[], runOnlyForDeploymentPostprocessing='0'))
test_resources_phase = add('phase:test:resources', dict(isa='PBXResourcesBuildPhase', buildActionMask='2147483647', files=[], runOnlyForDeploymentPostprocessing='0'))

app_proxy = add('proxy:app', dict(
    isa='PBXContainerItemProxy',
    containerPortal=uid('project'),
    proxyType='1',
    remoteGlobalIDString=app_target,
    remoteInfo='TalonShot',
))
test_dep_app = add('dep:test:app', dict(
    isa='PBXTargetDependency',
    target=app_target,
    targetProxy=app_proxy,
))

test_settings = dict(
    PRODUCT_NAME='$(TARGET_NAME)',
    PRODUCT_BUNDLE_IDENTIFIER=TEST_BUNDLE_ID,
    DEVELOPMENT_TEAM=DEFAULT_TEAM,
    CODE_SIGN_STYLE='Automatic',
    GENERATE_INFOPLIST_FILE='YES',
    TEST_HOST='$(BUILT_PRODUCTS_DIR)/TalonShot.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/TalonShot',
    BUNDLE_LOADER='$(TEST_HOST)',
)
test_target = add('target:TalonShotTests', dict(
    isa='PBXNativeTarget',
    buildConfigurationList=config_list('TalonShotTests', test_settings),
    buildPhases=[test_sources_phase, test_frameworks_phase, test_resources_phase],
    buildRules=[],
    dependencies=[test_dep_app],
    name='TalonShotTests',
    productName='TalonShotTests',
    productReference=test_product,
    productType='com.apple.product-type.bundle.unit-test',
))

# Root Project & Groups
products_group = add('group:products', dict(isa='PBXGroup', children=[app_product, ext_product, test_product], name='Products', sourceTree='<group>'))
main_group = add('group:main', dict(isa='PBXGroup', children=[shared_group, app_group, ext_group, test_group, products_group], sourceTree='<group>'))

root_id = add('project', dict(
    isa='PBXProject',
    attributes=dict(
        BuildIndependentTargetsInParallel='1',
        LastSwiftUpdateCheck='1600',
        LastUpgradeCheck='1600',
        TargetAttributes={
            app_target: dict(CreatedOnToolsVersion='16.0', ProvisioningStyle='Automatic'),
            ext_target: dict(CreatedOnToolsVersion='16.0', ProvisioningStyle='Automatic'),
            test_target: dict(CreatedOnToolsVersion='16.0', ProvisioningStyle='Automatic', TestTargetID=app_target),
        },
    ),
    buildConfigurationList=config_list('project', base_settings),
    compatibilityVersion='Xcode 14.0',
    developmentRegion='zh-Hans',
    hasScannedForEncodings='0',
    knownRegions=['zh-Hans', 'en', 'Base'],
    mainGroup=main_group,
    productRefGroup=products_group,
    projectDirPath='',
    projectRoot='',
    targets=[app_target, ext_target, test_target],
))

PROJECT.mkdir(parents=True, exist_ok=True)
(PROJECT / 'project.pbxproj').write_text(
    '// !$*UTF8*$!\n' + encode(dict(archiveVersion='1', classes={}, objectVersion='56', objects=objects, rootObject=root_id)) + '\n',
    encoding='utf-8',
)

# Shared Xcode Scheme
scheme_dir = PROJECT / 'xcshareddata' / 'xcschemes'
scheme_dir.mkdir(parents=True, exist_ok=True)
scheme_xml = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries>
      <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="TalonShot.app" BlueprintName="TalonShot" ReferencedContainer="container:TalonShot.xcodeproj"/>
      </BuildActionEntry>
      <BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{test_target}" BuildableName="TalonShotTests.xctest" BlueprintName="TalonShotTests" ReferencedContainer="container:TalonShot.xcodeproj"/>
      </BuildActionEntry>
    </BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES">
    <Testables>
      <TestableReference skipped="NO">
        <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{test_target}" BuildableName="TalonShotTests.xctest" BlueprintName="TalonShotTests" ReferencedContainer="container:TalonShot.xcodeproj"/>
      </TestableReference>
    </Testables>
  </TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">
      <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="TalonShot.app" BlueprintName="TalonShot" ReferencedContainer="container:TalonShot.xcodeproj"/>
    </BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">
      <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{app_target}" BuildableName="TalonShot.app" BlueprintName="TalonShot" ReferencedContainer="container:TalonShot.xcodeproj"/>
    </BuildableProductRunnable>
  </ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
(scheme_dir / 'TalonShot.xcscheme').write_text(scheme_xml, encoding='utf-8')
print(f'Generated {PROJECT}')
