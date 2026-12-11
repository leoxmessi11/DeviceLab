#!/usr/bin/env python3
"""Writes TouchAgent.xcodeproj: a tiny app plus the UI test that is the DeviceLab Touch Agent.
Run from Host/TouchAgent. Standard library only."""
import hashlib, os

def oid(name):  # stable 24-hex object ids
    return hashlib.md5(("touchagent." + name).encode()).hexdigest()[:24].upper()

O = {}
def add(name, body): O[oid(name)] = body; return oid(name)

app_src_ref = add("ref.app.swift", '{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = HostApp.swift; sourceTree = "<group>"; }')
agent_ref = add("ref.agent.swift", '{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = TouchAgent.swift; sourceTree = "<group>"; }')
app_prod = add("ref.app", '{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = TouchAgentHost.app; sourceTree = BUILT_PRODUCTS_DIR; }')
test_prod = add("ref.xctest", '{isa = PBXFileReference; explicitFileType = wrapper.cfbundle; includeInIndex = 0; path = TouchAgentUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR; }')

bf_app = add("bf.app", '{isa = PBXBuildFile; fileRef = %s; }' % app_src_ref)
bf_agent = add("bf.agent", '{isa = PBXBuildFile; fileRef = %s; }' % agent_ref)

def phase(name, kind, files):
    return add(name, '{isa = %s; buildActionMask = 2147483647; files = (%s ); runOnlyForDeploymentPostprocessing = 0; }' % (kind, "".join(f + ", " for f in files)))
app_src, app_fw, app_res = phase("ph.app.src", "PBXSourcesBuildPhase", [bf_app]), phase("ph.app.fw", "PBXFrameworksBuildPhase", []), phase("ph.app.res", "PBXResourcesBuildPhase", [])
t_src, t_fw = phase("ph.t.src", "PBXSourcesBuildPhase", [bf_agent]), phase("ph.t.fw", "PBXFrameworksBuildPhase", [])

# iOS 16 so that it also installs on an iPhone 8 (whose newest system is iOS 16).
common = '''ALWAYS_SEARCH_USER_PATHS = NO; CLANG_ENABLE_MODULES = YES; IPHONEOS_DEPLOYMENT_TARGET = 16.0; SDKROOT = iphoneos;
 SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; SWIFT_VERSION = 5.0; TARGETED_DEVICE_FAMILY = "1,2"; ENABLE_TESTABILITY = YES;
 SWIFT_ACTIVE_COMPILATION_CONDITIONS = DEBUG; ONLY_ACTIVE_ARCH = YES; DEBUG_INFORMATION_FORMAT = dwarf; CODE_SIGN_STYLE = Manual; CODE_SIGN_IDENTITY = "-";'''
def configs(name, settings):
    ids = [add("cfg.%s.%s" % (name, c), '{isa = XCBuildConfiguration; buildSettings = { %s }; name = %s; }' % (settings, c)) for c in ("Debug", "Release")]
    return add("cl." + name, '{isa = XCConfigurationList; buildConfigurations = (%s, ); defaultConfigurationIsVisible = 0; defaultConfigurationName = Debug; }' % ", ".join(ids))
cl_p = configs("p", common)
cl_a = configs("a", '''PRODUCT_NAME = TouchAgentHost; PRODUCT_BUNDLE_IDENTIFIER = com.leoxmessi11.DeviceLab.touchagent; GENERATE_INFOPLIST_FILE = YES;
 INFOPLIST_KEY_UILaunchScreen_Generation = YES; INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES; MARKETING_VERSION = 1.0; CURRENT_PROJECT_VERSION = 1;
 LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";''')
cl_t = configs("t", '''PRODUCT_NAME = TouchAgentUITests; PRODUCT_BUNDLE_IDENTIFIER = com.leoxmessi11.DeviceLab.touchagent.uitests; GENERATE_INFOPLIST_FILE = YES;
 TEST_TARGET_NAME = TouchAgentHost; LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks @loader_path/Frameworks";''')

project_id, app_t = oid("project"), oid("target.app")
add("target.app", '''{isa = PBXNativeTarget; buildConfigurationList = %s; buildPhases = (%s, %s, %s, ); buildRules = ( ); dependencies = ( );
 name = TouchAgentHost; productName = TouchAgentHost; productReference = %s; productType = "com.apple.product-type.application"; }''' % (cl_a, app_src, app_fw, app_res, app_prod))
proxy = add("proxy", '{isa = PBXContainerItemProxy; containerPortal = %s; proxyType = 1; remoteGlobalIDString = %s; remoteInfo = TouchAgentHost; }' % (project_id, app_t))
tdep = add("tdep", '{isa = PBXTargetDependency; target = %s; targetProxy = %s; }' % (app_t, proxy))
test_t = add("target.test", '''{isa = PBXNativeTarget; buildConfigurationList = %s; buildPhases = (%s, %s, ); buildRules = ( ); dependencies = (%s, );
 name = TouchAgentUITests; productName = TouchAgentUITests; productReference = %s; productType = "com.apple.product-type.bundle.ui-testing"; }''' % (cl_t, t_src, t_fw, tdep, test_prod))

g_src = add("g.src", '{isa = PBXGroup; children = (%s, %s, ); path = Agent; sourceTree = "<group>"; }' % (app_src_ref, agent_ref))
g_prod = add("g.prod", '{isa = PBXGroup; children = (%s, %s, ); name = Products; sourceTree = "<group>"; }' % (app_prod, test_prod))
g_main = add("g.main", '{isa = PBXGroup; children = (%s, %s, ); sourceTree = "<group>"; }' % (g_src, g_prod))
add("project", '''{isa = PBXProject; attributes = {BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1600; LastUpgradeCheck = 1600;
 TargetAttributes = {%s = {TestTargetID = %s; }; }; }; buildConfigurationList = %s; compatibilityVersion = "Xcode 15.0"; developmentRegion = en;
 hasScannedForEncodings = 0; knownRegions = (en, Base, ); mainGroup = %s; productRefGroup = %s; projectDirPath = ""; projectRoot = "";
 targets = (%s, %s, ); }''' % (test_t, app_t, cl_p, g_main, g_prod, app_t, test_t))

out = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n"
for k in sorted(O): out += "\t\t%s = %s;\n" % (k, " ".join(O[k].split()))
out += "\t};\n\trootObject = %s;\n}\n" % project_id
os.makedirs("TouchAgent.xcodeproj/xcshareddata/xcschemes", exist_ok=True)
open("TouchAgent.xcodeproj/project.pbxproj", "w").write(out)

ref = lambda tid, name, prod: '<BuildableReference BuildableIdentifier = "primary" BlueprintIdentifier = "%s" BuildableName = "%s" BlueprintName = "%s" ReferencedContainer = "container:TouchAgent.xcodeproj"></BuildableReference>' % (tid, prod, name)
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
''' % (ref(app_t, "TouchAgentHost", "TouchAgentHost.app"), ref(test_t, "TouchAgentUITests", "TouchAgentUITests.xctest"), ref(app_t, "TouchAgentHost", "TouchAgentHost.app"))
open("TouchAgent.xcodeproj/xcshareddata/xcschemes/TouchAgent.xcscheme", "w").write(scheme)
print("wrote TouchAgent.xcodeproj with", len(O), "objects")
