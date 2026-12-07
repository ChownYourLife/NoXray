// NoXray's bridge to Xray on Android: libxray.so, loaded by the app's VpnService (Xray.kt). The
// core runs inside the app and reads the VPN's packets through its own tun inbound.
//
// `tool/build_core.sh android` copies this file into the Xray-core checkout for the build and
// compiles it with -buildmode=c-shared and the NDK's clang.
package main

/*
#include <jni.h>
#include <stdlib.h>

static const char *nx_chars(JNIEnv *env, jstring s) { return (*env)->GetStringUTFChars(env, s, NULL); }
static void nx_release(JNIEnv *env, jstring s, const char *c) { (*env)->ReleaseStringUTFChars(env, s, c); }
static jstring nx_string(JNIEnv *env, const char *c) { return (*env)->NewStringUTF(env, c); }
*/
import "C"

import (
	"os"
	"strconv"
	"sync"
	"unsafe"

	"github.com/xtls/xray-core/core"
	_ "github.com/xtls/xray-core/main/distro/all"
)

var (
	lock     sync.Mutex
	instance *core.Instance
	// Short-lived instances for delay tests, by the id the app gave them.
	tests = map[string]*core.Instance{}
)

func goString(env *C.JNIEnv, s C.jstring) string {
	c := C.nx_chars(env, s)
	defer C.nx_release(env, s, c)
	return C.GoString(c)
}

func javaString(env *C.JNIEnv, s string) C.jstring {
	c := C.CString(s)
	defer C.free(unsafe.Pointer(c))
	return C.nx_string(env, c)
}

func stop() {
	if instance != nil {
		instance.Close()
		instance = nil
	}
}

// Xray.start(config, assets, fd): null when Xray runs, otherwise why it doesn't.
//
//export Java_io_github_chownyourlife_noxray_Xray_start
func Java_io_github_chownyourlife_noxray_Xray_start(env *C.JNIEnv, class C.jclass, config, assets C.jstring, fd C.jint) C.jstring {
	lock.Lock()
	defer lock.Unlock()
	stop()
	// Set from Go: the copy of the environment Go took when the library loaded doesn't see Java's changes.
	os.Setenv("XRAY_LOCATION_ASSET", goString(env, assets))
	os.Setenv("XRAY_TUN_FD", strconv.Itoa(int(fd)))
	server, err := core.StartInstance("json", []byte(goString(env, config)))
	if err != nil {
		return javaString(env, err.Error())
	}
	instance = server
	return 0
}

//export Java_io_github_chownyourlife_noxray_Xray_stop
func Java_io_github_chownyourlife_noxray_Xray_stop(env *C.JNIEnv, class C.jclass) {
	lock.Lock()
	defer lock.Unlock()
	stop()
}

// Xray.startTest(id, config, assets): runs a delay-test config next to the VPN's instance. Null, or why it couldn't start.
//
//export Java_io_github_chownyourlife_noxray_Xray_startTest
func Java_io_github_chownyourlife_noxray_Xray_startTest(env *C.JNIEnv, class C.jclass, id, config, assets C.jstring) C.jstring {
	lock.Lock()
	defer lock.Unlock()
	os.Setenv("XRAY_LOCATION_ASSET", goString(env, assets))
	server, err := core.StartInstance("json", []byte(goString(env, config)))
	if err != nil {
		return javaString(env, err.Error())
	}
	tests[goString(env, id)] = server
	return 0
}

//export Java_io_github_chownyourlife_noxray_Xray_stopTest
func Java_io_github_chownyourlife_noxray_Xray_stopTest(env *C.JNIEnv, class C.jclass, id C.jstring) {
	key := goString(env, id)
	lock.Lock()
	server := tests[key]
	delete(tests, key)
	lock.Unlock()
	if server != nil {
		server.Close()
	}
}

func main() {}
