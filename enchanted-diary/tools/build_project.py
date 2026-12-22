#!/usr/bin/env python3
"""Writes EnchantedDiary.xcodeproj. Source folders are synchronised groups, so adding a file needs no change here."""
from pathlib import Path

root = Path(__file__).resolve().parent.parent / "EnchantedDiary.xcodeproj"
_n = 0
ids = {}
def i(key):
    if key not in ids:
        ids[key] = f"ED{len(ids) + 1:022X}"
    return ids[key]

def settings(d, indent):
    pad = "\t" * indent
    out = ""
    for k, v in sorted(d.items()):
        v = str(v)
        if not v or any(c not in "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/" for c in v):
            v = '"' + v.replace('"', '\\"') + '"'
        out += f"{pad}{k} = {v};\n"
    return out

BASE = {
    "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES", "GCC_WARN_UNUSED_VARIABLE": "YES", "SDKROOT": "iphoneos",
    "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "TARGETED_DEVICE_FAMILY": "2", "SWIFT_VERSION": "5.0",
    "CODE_SIGN_STYLE": "Automatic", "DEVELOPMENT_TEAM": "", "MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "1",
    "ASSETCATALOG_COMPILER_GENERATE_SWIFT_ASSET_SYMBOL_EXTENSIONS": "NO", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "SUPPORTS_MACCATALYST": "NO",
}
DEBUG = {"DEBUG_INFORMATION_FORMAT": "dwarf", "ENABLE_TESTABILITY": "YES", "GCC_OPTIMIZATION_LEVEL": "0", "ONLY_ACTIVE_ARCH": "YES",
         "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG", "SWIFT_OPTIMIZATION_LEVEL": "-Onone"}
RELEASE = {"DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_COMPILATION_MODE": "wholemodule", "SWIFT_OPTIMIZATION_LEVEL": "-O", "VALIDATE_PRODUCT": "YES"}
APP = {
    "PRODUCT_BUNDLE_IDENTIFIER": "com.example.enchanteddiary", "PRODUCT_NAME": "$(TARGET_NAME)",
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "GENERATE_INFOPLIST_FILE": "YES", "INFOPLIST_FILE": "Config/Info.plist", "INFOPLIST_KEY_CFBundleDisplayName": "Diary",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES", "INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents": "YES",
    "INFOPLIST_KEY_UILaunchScreen_Generation": "YES", "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.lifestyle",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad": "UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight",
    "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks",
}
UNIT = {"PRODUCT_BUNDLE_IDENTIFIER": "com.example.enchanteddiary.tests", "PRODUCT_NAME": "$(TARGET_NAME)", "GENERATE_INFOPLIST_FILE": "YES",
        "BUNDLE_LOADER": "$(TEST_HOST)", "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/EnchantedDiary.app/EnchantedDiary"}
UI = {"PRODUCT_BUNDLE_IDENTIFIER": "com.example.enchanteddiary.uitests", "PRODUCT_NAME": "$(TARGET_NAME)", "GENERATE_INFOPLIST_FILE": "YES",
      "TEST_TARGET_NAME": "EnchantedDiary"}

TARGETS = [
    ("EnchantedDiary", "com.apple.product-type.application", "EnchantedDiary.app", "wrapper.application", APP),
    ("EnchantedDiaryTests", "com.apple.product-type.bundle.unit-test", "EnchantedDiaryTests.xctest", "wrapper.cfbundle", UNIT),
    ("EnchantedDiaryUITests", "com.apple.product-type.bundle.ui-testing", "EnchantedDiaryUITests.xctest", "wrapper.cfbundle", UI),
]
o = []
def obj(key, isa, body): o.append(f"\t\t{i(key)} = {{\n\t\t\tisa = {isa};\n{body}\t\t}};\n")
def lst(name, keys): return f"\t\t\t{name} = (\n" + "".join(f"\t\t\t\t{i(k)},\n" for k in keys) + "\t\t\t);\n"
def configs(key, debug, release):
    for n, d in (("Debug", debug), ("Release", release)):
        o.append(f"\t\t{i(key + n)} = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n{settings(d, 4)}\t\t\t}};\n\t\t\tname = {n};\n\t\t}};\n")
    obj(key, "XCConfigurationList", lst("buildConfigurations", [key + "Debug", key + "Release"]) + "\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n")

for name, kind, product, filetype, conf in TARGETS:
    obj(name + "folder", "PBXFileSystemSynchronizedRootGroup", f'\t\t\tpath = {name};\n\t\t\tsourceTree = "<group>";\n')
    obj(name + "product", "PBXFileReference", f'\t\t\texplicitFileType = {filetype};\n\t\t\tincludeInIndex = 0;\n\t\t\tpath = {product};\n\t\t\tsourceTree = BUILT_PRODUCTS_DIR;\n')
    linked = name != "EnchantedDiaryUITests"
    for phase in ("Sources", "Frameworks", "Resources"):
        files = [name + "core"] if phase == "Frameworks" and linked else []
        obj(name + phase, f"PBX{phase}BuildPhase", "\t\t\tbuildActionMask = 2147483647;\n" + lst("files", files) + "\t\t\trunOnlyForDeploymentPostprocessing = 0;\n")
    if linked:
        obj(name + "core", "PBXBuildFile", f"\t\t\tproductRef = {i(name + 'dep')};\n")
        obj(name + "dep", "XCSwiftPackageProductDependency", f"\t\t\tpackage = {i('package')};\n\t\t\tproductName = DiaryCore;\n")
    deps = []
    if name != "EnchantedDiary":
        obj(name + "proxy", "PBXContainerItemProxy", f"\t\t\tcontainerPortal = {i('project')};\n\t\t\tproxyType = 1;\n\t\t\tremoteGlobalIDString = {i('EnchantedDiary')};\n\t\t\tremoteInfo = EnchantedDiary;\n")
        obj(name + "on", "PBXTargetDependency", f"\t\t\ttarget = {i('EnchantedDiary')};\n\t\t\ttargetProxy = {i(name + 'proxy')};\n")
        deps = [name + "on"]
    configs(name + "configs", conf, conf)
    obj(name, "PBXNativeTarget", f"\t\t\tbuildConfigurationList = {i(name + 'configs')};\n" + lst("buildPhases", [name + p for p in ("Sources", "Frameworks", "Resources")])
        + lst("buildRules", []) + lst("dependencies", deps) + lst("fileSystemSynchronizedGroups", [name + "folder"])
        + f"\t\t\tname = {name};\n" + lst("packageProductDependencies", [name + "dep"] if linked else [])
        + f'\t\t\tproductName = {name};\n\t\t\tproductReference = {i(name + "product")};\n\t\t\tproductType = "{kind}";\n')

obj("package", "XCLocalSwiftPackageReference", "\t\t\trelativePath = DiaryCore;\n")
obj("info", "PBXFileReference", '\t\t\tlastKnownFileType = text.plist.xml;\n\t\t\tname = Info.plist;\n\t\t\tpath = Config/Info.plist;\n\t\t\tsourceTree = "<group>";\n')
obj("products", "PBXGroup", lst("children", [t[0] + "product" for t in TARGETS]) + '\t\t\tname = Products;\n\t\t\tsourceTree = "<group>";\n')
obj("main", "PBXGroup", lst("children", [t[0] + "folder" for t in TARGETS] + ["info", "products"]) + '\t\t\tsourceTree = "<group>";\n')
configs("projectconfigs", BASE | DEBUG, BASE | RELEASE)
obj("project", "PBXProject", "\t\t\tattributes = {\n\t\t\t\tBuildIndependentTargetsInParallel = 1;\n\t\t\t\tLastUpgradeCheck = 1640;\n\t\t\t};\n"
    + f"\t\t\tbuildConfigurationList = {i('projectconfigs')};\n\t\t\tdevelopmentRegion = en;\n\t\t\thasScannedForEncodings = 0;\n\t\t\tknownRegions = (\n\t\t\t\ten,\n\t\t\t\tBase,\n\t\t\t);\n"
    + f"\t\t\tmainGroup = {i('main')};\n\t\t\tminimizedProjectReferenceProxies = 1;\n" + lst("packageReferences", ["package"])
    + f"\t\t\tpreferredProjectObjectVersion = 77;\n\t\t\tproductRefGroup = {i('products')};\n\t\t\tprojectDirPath = \"\";\n\t\t\tprojectRoot = \"\";\n" + lst("targets", [t[0] for t in TARGETS]))

(root / "project.pbxproj").write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 77;\n\tobjects = {\n"
    + "".join(o) + f"\t}};\n\trootObject = {i('project')};\n}}\n")

def ref(name, product):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{i(name)}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:EnchantedDiary.xcodeproj"/>'
app = ref("EnchantedDiary", "EnchantedDiary.app")
tests = "".join(f'<TestableReference skipped="NO">{ref(t[0], t[2])}</TestableReference>' for t in TARGETS[1:])
(root / "xcshareddata/xcschemes/EnchantedDiary.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1640" version="1.7">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{app}</BuildActionEntry></BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables>{tests}</Testables></TestAction>
<LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{app}</BuildableProductRunnable></LaunchAction>
<ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{app}</BuildableProductRunnable></ProfileAction>
<AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
