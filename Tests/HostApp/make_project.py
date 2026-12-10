#!/usr/bin/env python3
"""Writes DeviceLabHost.xcodeproj: a host app (the real DeviceLab app) plus the
DeviceLabTests unit-test bundle running inside it. Run from Tests/HostApp."""
import hashlib, os, glob

def oid(name):  # stable 24-hex object ids
    return hashlib.md5(name.encode()).hexdigest()[:24].upper()

tests = sorted(os.path.basename(p) for p in glob.glob("../DeviceLabTests/*.swift"))
O = {}
def add(name, body): O[oid(name)] = body; return oid(name)

host_ref = add("ref.HostLink", '{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = HostLink.swift; sourceTree = "<group>"; }')
plist_ref = add("ref.plist", '{isa = PBXFileReference; lastKnownFileType = text.plist.xml; name = Info.plist; path = ../../Info.plist; sourceTree = "<group>"; }')
app_prod = add("ref.app", '{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = DeviceLabHost.app; sourceTree = BUILT_PRODUCTS_DIR; }')
test_prod = add("ref.xctest", '{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = DeviceLabTests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }')
test_refs = [add("ref.t." + t, '{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = %s; sourceTree = "<group>"; }' % t) for t in tests]

pkg = add("pkg", '{isa = XCLocalSwiftPackageReference; relativePath = ../..; }')
dep_app = add("dep.app", '{isa = XCSwiftPackageProductDependency; package = %s; productName = DeviceLab; }' % pkg)
dep_test = add("dep.test", '{isa = XCSwiftPackageProductDependency; package = %s; productName = DeviceLab; }' % pkg)

bf_host = add("bf.HostLink", '{isa = PBXBuildFile; fileRef = %s; }' % host_ref)
bf_lib = add("bf.lib", '{isa = PBXBuildFile; productRef = %s; }' % dep_app)
bf_tests = [add("bf.t." + t, '{isa = PBXBuildFile; fileRef = %s; }' % r) for t, r in zip(tests, test_refs)]

app_src = add("ph.app.src", '{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (%s, ); runOnlyForDeploymentPostprocessing = 0; }' % bf_host)
app_fw = add("ph.app.fw", '{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = (%s, ); runOnlyForDeploymentPostprocessing = 0; }' % bf_lib)
app_res = add("ph.app.res", '{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ( ); runOnlyForDeploymentPostprocessing = 0; }')
t_src = add("ph.t.src", '{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (%s, ); runOnlyForDeploymentPostprocessing = 0; }' % ", ".join(bf_tests))
t_fw = add("ph.t.fw", '{isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ( ); runOnlyForDeploymentPostprocessing = 0; }')

common = '''ALWAYS_SEARCH_USER_PATHS = NO; CLANG_ENABLE_MODULES = YES; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SDKROOT = iphoneos;
 SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; SWIFT_VERSION = 5.0; TARGETED_DEVICE_FAMILY = "1,2"; ENABLE_TESTABILITY = YES;
 SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG; ONLY_ACTIVE_ARCH = YES; DEBUG_INFORMATION_FORMAT = dwarf; CODE_SIGN_STYLE = Manual;'''
proj_cfg = [add("cfg.p." + c, '{isa = XCBuildConfiguration; buildSettings = { %s }; name = %s; }' % (common, c)) for c in ("Debug", "Release")]
app_settings = '''PRODUCT_NAME = DeviceLabHost; PRODUCT_BUNDLE_IDENTIFIER = com.leoxmessi11.DeviceLab.qahost; INFOPLIST_FILE = ../../Info.plist;
 GENERATE_INFOPLIST_FILE = YES; INFOPLIST_KEY_UILaunchScreen_Generation = YES; INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES;
 CODE_SIGN_IDENTITY = "-"; DEAD_CODE_STRIPPING = NO; MARKETING_VERSION = 1.0; CURRENT_PROJECT_VERSION = 1; LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";'''
app_cfg = [add("cfg.a." + c, '{isa = XCBuildConfiguration; buildSettings = { %s }; name = %s; }' % (app_settings, c)) for c in ("Debug", "Release")]
t_settings = '''PRODUCT_NAME = DeviceLabTests; PRODUCT_BUNDLE_IDENTIFIER = com.leoxmessi11.DeviceLab.qatests; GENERATE_INFOPLIST_FILE = YES;
 TEST_HOST = "$(BUILT_PRODUCTS_DIR)/DeviceLabHost.app/DeviceLabHost"; BUNDLE_LOADER = "$(TEST_HOST)"; CODE_SIGN_IDENTITY = "-";
 LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks @loader_path/Frameworks";'''
t_cfg = [add("cfg.t." + c, '{isa = XCBuildConfiguration; buildSettings = { %s }; name = %s; }' % (t_settings, c)) for c in ("Debug", "Release")]
def cfglist(n, ids): return add("cl." + n, '{isa = XCConfigurationList; buildConfigurations = (%s, ); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug; }' % ", ".join(ids))
cl_p, cl_a, cl_t = cfglist("p", proj_cfg), cfglist("a", app_cfg), cfglist("t", t_cfg)

project_id = oid("project")
app_t = oid("target.app")
add("target.app", '''{isa = PBXNativeTarget; buildConfigurationList = %s; buildPhases = (%s, %s, %s, ); buildRules = ( ); dependencies = ( );
 name = DeviceLabHost; packageProductDependencies = (%s, ); productName = DeviceLabHost; productReference = %s; productType = "com.apple.product-type.application"; }''' % (cl_a, app_src, app_fw, app_res, dep_app, app_prod))
proxy = add("proxy", '{isa = PBXContainerItemProxy; containerPortal = %s; proxyType = 1; remoteGlobalIDString = %s; remoteInfo = DeviceLabHost; }' % (project_id, app_t))
tdep = add("tdep", '{isa = PBXTargetDependency; target = %s; targetProxy = %s; }' % (app_t, proxy))
test_t = add("target.test", '''{isa = PBXNativeTarget; buildConfigurationList = %s; buildPhases = (%s, %s, ); buildRules = ( ); dependencies = (%s, );
 name = DeviceLabTests; packageProductDependencies = (%s, ); productName = DeviceLabTests; productReference = %s; productType = "com.apple.product-type.bundle.unit-test"; }''' % (cl_t, t_src, t_fw, tdep, dep_test, test_prod))

g_tests = add("g.tests", '{isa = PBXGroup; children = (%s, ); name = DeviceLabTests; path = ../DeviceLabTests; sourceTree = "<group>"; }' % ", ".join(test_refs))
g_prod = add("g.prod", '{isa = PBXGroup; children = (%s, %s, ); name = Products; sourceTree = "<group>"; }' % (app_prod, test_prod))
g_main = add("g.main", '{isa = PBXGroup; children = (%s, %s, %s, %s, ); sourceTree = "<group>"; }' % (host_ref, plist_ref, g_tests, g_prod))
add("project", '''{isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1600; LastUpgradeCheck = 1600;
 TargetAttributes = {%s = {TestTargetID = %s; }; }; }; buildConfigurationList = %s; compatibilityVersion = "Xcode 15.0"; developmentRegion = en;
 hasScannedForEncodings = 0; knownRegions = (en, Base, ); mainGroup = %s; packageReferences = (%s, ); productRefGroup = %s; projectDirPath = ""; projectRoot = "";
 targets = (%s, %s, ); }''' % (test_t, app_t, cl_p, g_main, pkg, g_prod, app_t, test_t))

out = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 60;\n\tobjects = {\n"
for k in sorted(O): out += "\t\t%s = %s;\n" % (k, " ".join(O[k].split()))
out += "\t};\n\trootObject = %s;\n}\n" % project_id
os.makedirs("DeviceLabHost.xcodeproj/xcshareddata/xcschemes", exist_ok=True)
open("DeviceLabHost.xcodeproj/project.pbxproj", "w").write(out)

ref = lambda tid, name, prod: '<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "%s" BuildableName = "%s" BlueprintName = "%s" ReferencedContainer = "container:DeviceLabHost.xcodeproj"></BuildableReference>' % (tid, prod, name)
scheme = '''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion = "1600" version = "1.7">
 <BuildAction parallelizeBuildables = "YES" buildImplicitDependencies = "YES">
  <BuildActionEntries>
   <BuildActionEntry buildForTesting = "YES" buildForRunning = "YES" buildForProfiling = "NO" buildForArchiving = "NO" buildForAnalyzing = "NO">%s</BuildActionEntry>
  </BuildActionEntries>
 </BuildAction>
 <TestAction buildConfiguration = "Debug" selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv = "YES">
  <Testables>
   <TestableReference skipped = "NO">%s</TestableReference>
  </Testables>
 </TestAction>
 <LaunchAction buildConfiguration = "Debug" launchStyle = "0" useCustomWorkingDirectory = "NO" ignoresPersistentStateOnLaunch = "NO" debugDocumentVersioning = "YES" debugServiceExtension = "internal" allowLocationSimulation = "YES">
  <BuildableProductRunnable runnableDebuggingMode = "0">%s</BuildableProductRunnable>
 </LaunchAction>
</Scheme>
''' % (ref(app_t, "DeviceLabHost", "DeviceLabHost.app"), ref(test_t, "DeviceLabTests", "DeviceLabTests.xctest"), ref(app_t, "DeviceLabHost", "DeviceLabHost.app"))
open("DeviceLabHost.xcodeproj/xcshareddata/xcschemes/DeviceLabHost.xcscheme", "w").write(scheme)
print("wrote project with", len(O), "objects;", len(tests), "test files")
