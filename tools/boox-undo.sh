#!/bin/sh
# Вернуть приложения Boox, отключённые 28.11.2026: sh tools/boox-undo.sh
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.onyx.mail
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.onyx.aiassistant
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.onyx.musicplayer
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.onyx.voicerecorder
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.onyx.android.production.test
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.android.dreams.phototable
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.android.quicksearchbox
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.android.printservice.recommendation
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.google.android.apps.restore
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.google.android.gms.location.history
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.qualcomm.embms
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.android.vending
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.google.android.gms
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.google.android.gsf
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.onyx.android.ksync
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.onyx.appmarket
adb -s ${BOOX_ADB:?задай BOOX_ADB (адрес Boox) или запусти через just} shell pm enable com.google.android.tts
