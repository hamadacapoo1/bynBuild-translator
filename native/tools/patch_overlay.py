import sys

p = "android/app/src/main/AndroidManifest.xml"
s = open(p, encoding="utf-8").read()

if "<application" not in s or "</application>" not in s or "</activity>" not in s:
    sys.exit("application/activity tag not found in manifest")

# صلاحيات الفقاعة العايمة (العرض فوق التطبيقات + خدمة أمامية)
perms = [
    "android.permission.SYSTEM_ALERT_WINDOW",
    "android.permission.FOREGROUND_SERVICE_SPECIAL_USE",
]
add = "".join('    <uses-permission android:name="%s"/>\n' % x for x in perms if x not in s)
if add:
    s = s.replace("<application", add + "    <application", 1)

# استقبال الفيديو كملف من تطبيقات أخرى (مشاركة)
if 'android:mimeType="video/*"' not in s:
    flt = (
        "<intent-filter>\n"
        '                <action android:name="android.intent.action.SEND"/>\n'
        '                <category android:name="android.intent.category.DEFAULT"/>\n'
        '                <data android:mimeType="video/*"/>\n'
        "            </intent-filter>\n"
        "        </activity>"
    )
    s = s.replace("</activity>", flt, 1)

# الفقاعة العايمة + خدمة إمكانية الوصول (احتياطي) + نشاط قراءة الحافظة
if ".BubbleService" not in s:
    block = (
        '    <service android:name=".BubbleService" android:exported="false" '
        'android:foregroundServiceType="specialUse">\n'
        '        <property android:name="android.app.PROPERTY_SPECIAL_USE_FGS_SUBTYPE" '
        'android:value="floating_video_actions"/>\n'
        "    </service>\n"
        '    <service android:name=".VtAccessibilityService" android:exported="true" '
        'android:label="@string/vt_a11y_label" '
        'android:permission="android.permission.BIND_ACCESSIBILITY_SERVICE">\n'
        "        <intent-filter>\n"
        '            <action android:name="android.accessibilityservice.AccessibilityService"/>\n'
        "        </intent-filter>\n"
        '        <meta-data android:name="android.accessibilityservice" '
        'android:resource="@xml/vt_accessibility"/>\n'
        "    </service>\n"
        '    <activity android:name=".ClipActivity" android:exported="false" '
        'android:theme="@android:style/Theme.Translucent.NoTitleBar" '
        'android:excludeFromRecents="true" android:taskAffinity="" android:noHistory="true"/>\n'
        "    </application>"
    )
    s = s.replace("</application>", block, 1)

open(p, "w", encoding="utf-8").write(s)
print("overlay + share-video manifest patch OK")
