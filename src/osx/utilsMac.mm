#import <Foundation/Foundation.h>
#import <Cocoa/Cocoa.h>
#include <limits.h>
#include <stdio.h>

extern "C" {    
    void fillApplicationDirectory(char* vmPath);
}

void fillApplicationDirectory(char* vmPath){
    if (!vmPath) {
        return;
    }
    NSURL *appFolder = [[[NSBundle mainBundle] bundleURL] URLByDeletingLastPathComponent];
    const char *path = [appFolder fileSystemRepresentation];
    if (!path) {
        vmPath[0] = '\0';
        return;
    }
    snprintf(vmPath, PATH_MAX, "%s", path);
}
