#include "pharovm/fileDialog.h"
#include "pharovm/pathUtilities.h"

bool
vm_file_dialog_is_nop(void)
{
	return true;
}

VMErrorCode
vm_file_dialog_run_modal_open(VMFileDialog *dialog)
{
	if(!dialog) return VM_ERROR_NULL_POINTER;

	dialog->succeeded = false;
	dialog->selectedFileName = NULL;
	if(!dialog->defaultFileNameAndPath) return VM_ERROR_NULL_POINTER;

	dialog->selectedFileName = strdup(dialog->defaultFileNameAndPath);
	if(!dialog->selectedFileName) return VM_ERROR_OUT_OF_MEMORY;

	dialog->succeeded = true;
	return VM_SUCCESS;
}
