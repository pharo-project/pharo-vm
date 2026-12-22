#include "pharovm/pharoClient.h"

#include <windows.h>
#include <shellapi.h>

int CALLBACK
WinMain(HINSTANCE hInstance, HINSTANCE hPrevInstance, LPSTR lpCmdLine, int nCmdShow)
{
	
	char  **argsInUtf8 = NULL;
	LPWSTR *wideArgs;
	int numberOfArgs;
	int totalSize = 0;
	char *currentString;
	int *sizes;
	int i;

	/*
		Converting the arguments from wide char strings to UTF8 strings.
	*/

	wideArgs = CommandLineToArgvW(GetCommandLineW(), &numberOfArgs);
	if( NULL == wideArgs )
	{
		logErrorFromGetLastError("CommandLineToArgvW failed");
		return 0;
	}

	sizes = (int*)malloc(sizeof(int)*numberOfArgs);
	if( NULL == sizes )
	{
		logError("Failed to allocate argument size array");
		LocalFree(wideArgs);
		return 1;
	}
   
	for( i=0; i<numberOfArgs; i++){
		sizes[i] = WideCharToMultiByte(CP_UTF8, 0, wideArgs[i], -1, NULL, 0, NULL, FALSE);
		if( sizes[i] <= 0 )
		{
			logErrorFromGetLastError("WideCharToMultiByte sizing failed");
			free((void*)sizes);
			LocalFree(wideArgs);
			return 1;
		}
		totalSize += sizes[i];
	}

	totalSize += sizeof(char*) * numberOfArgs;
	argsInUtf8 = malloc(totalSize);
	if( NULL == argsInUtf8 )
	{
		logError("Failed to allocate UTF-8 argument buffer");
		free((void*)sizes);
		LocalFree(wideArgs);
		return 1;
	}
	
	currentString = (char *)&argsInUtf8[numberOfArgs];
	
	for( i=0; i<numberOfArgs; i++){
		argsInUtf8[i] = currentString;
		if( WideCharToMultiByte(CP_UTF8, 0, wideArgs[i], -1, currentString, sizes[i], NULL, FALSE) <= 0 )
		{
			logErrorFromGetLastError("WideCharToMultiByte conversion failed");
			free((void*)argsInUtf8);
			free((void*)sizes);
			LocalFree(wideArgs);
			return 1;
		}
		currentString = currentString + sizes[i];
	}

	LocalFree(wideArgs);
	free((void*)sizes);

    return vm_main(numberOfArgs, (const char **)argsInUtf8, (const char**)environ);
}
