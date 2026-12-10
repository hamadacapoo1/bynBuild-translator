import glob, os, shutil, sys

# Fixed release signing: same keystore on every build, so updates install over old versions.
STORE_PASS = "v4XByDqsA3fWSnJM"
KEY_ALIAS = "videotranslator"
KEY_PASS = "v4XByDqsA3fWSnJM"

src = "native/signing/release.keystore"
dst = "android/app/release.keystore"
if not os.path.isfile(src):
    sys.exit("keystore not found: " + src)
shutil.copyfile(src, dst)

kts = "android/app/build.gradle.kts"
groovy = "android/app/build.gradle"

if os.path.isfile(kts):
    p = kts
    s = open(p, encoding="utf-8").read()
    block = (
        "    signingConfigs {\n"
        '        create("release") {\n'
        '            storeFile = file("release.keystore")\n'
        '            storePassword = "%s"\n'
        '            keyAlias = "%s"\n'
        '            keyPassword = "%s"\n'
        "        }\n"
        "    }\n\n"
    ) % (STORE_PASS, KEY_ALIAS, KEY_PASS)
    old_use = 'signingConfigs.getByName("debug")'
    new_use = 'signingConfigs.getByName("release")'
elif os.path.isfile(groovy):
    p = groovy
    s = open(p, encoding="utf-8").read()
    block = (
        "    signingConfigs {\n"
        "        release {\n"
        "            storeFile file('release.keystore')\n"
        "            storePassword '%s'\n"
        "            keyAlias '%s'\n"
        "            keyPassword '%s'\n"
        "        }\n"
        "    }\n\n"
    ) % (STORE_PASS, KEY_ALIAS, KEY_PASS)
    old_use = "signingConfigs.debug"
    new_use = "signingConfigs.release"
else:
    sys.exit("android/app build.gradle(.kts) not found")

if "release.keystore" in s:
    print("signing already configured")
    sys.exit(0)
if "buildTypes {" not in s or old_use not in s:
    sys.exit("could not find buildTypes/debug signing in " + p)
s = s.replace("    buildTypes {", block + "    buildTypes {", 1)
s = s.replace(old_use, new_use, 1)
open(p, "w", encoding="utf-8").write(s)
print("fixed release signing OK in", p)
