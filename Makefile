TARGET := iphone:clang:latest:15.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = VCam
VCam_FILES = Tweak.xm
VCam_FRAMEWORKS = UIKit AVFoundation CoreMedia CoreVideo CoreImage QuartzCore
VCam_CFLAGS = -fobjc-arc
VCam_FILTER = com.apple.camera com.zhiliaoapp.musically com.burbn.instagram com.toyopagroup.picaboo com.atebits.Tweetie2 com.google.ios.youtube com.tencent.xin com.whatsapp com.facebook.Facebook com.facebook.Messenger com.skype.skype com.zoom.videomeetings com.google.Tachyon com.microsoft.teams com.hammerandchisel.discord com.linkedin.LinkedIn com.imo.im com.kwai.video com.snapchat.snapchat
