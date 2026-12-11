#import <Foundation/Foundation.h>
#import <MacTypes.h>
#import <AppKit/AppKit.h>
#include "pharovm/fileDialog.h"
#include "pharovm/stringUtilities.h"
#include <string.h>

bool
vm_file_dialog_is_nop(void)
{
	return false;
}

VMErrorCode
vm_file_dialog_run_modal_open(VMFileDialog *dialog)
{
    if(!dialog)
        return VM_ERROR_NULL_POINTER;

    NSString *allowedExtension = nil;
    if(dialog->filterExtension && dialog->filterExtension[0] == '.')
    {
        allowedExtension = [NSString stringWithUTF8String: dialog->filterExtension + 1];
    }

    // No image file is specified. Display the file open dialog.
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    if(dialog->title)
        panel.title = [NSString stringWithUTF8String: dialog->title];
    if(dialog->message)
        panel.message = [NSString stringWithUTF8String: dialog->message];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;

    if(allowedExtension != nil)
    {
        panel.allowedFileTypes = [NSArray arrayWithObjects: allowedExtension, nil];
    }

    dialog->succeeded = false;
    dialog->selectedFileName = NULL;

    NSInteger clickedButton = [panel runModal];
    if(clickedButton == NSModalResponseOK)
    {
        for (NSURL *url in [panel URLs])
        {
            if([url isFileURL])
            {
                const char *utf8Path = [url.path UTF8String];
                if(!utf8Path)
                    return VM_ERROR;
                dialog->selectedFileName = strdup(utf8Path);
                if(!dialog->selectedFileName)
                    return VM_ERROR_OUT_OF_MEMORY;
                dialog->succeeded = true;
                break;
            }
        }
    }

    return VM_SUCCESS;
}
