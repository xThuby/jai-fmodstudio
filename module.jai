FMOD_VECTOR :: Vector3;
FMOD_BOOL :: bool;

#if OS == .WINDOWS {
    #load "windows.jai";
} else #if OS == .LINUX {
    #load "linux.jai";
} else #if OS == .MACOS {
    #load "macos.jai";
}

#scope_module

#import "Basic";
#import "Math";
