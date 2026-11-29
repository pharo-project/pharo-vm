#include <stdlib.h>
#include <stdint.h>
#include <string.h>

#ifdef WIN32
#include "pharovm/stringUtilities.h"
#include <windows.h>
#endif

/*
  Receives the key as a uint8_t array that is not 0 terminated. 
  It returns a new allocated string zero terminated. With the value. It is the caller responsability to free it.
  Return -1 on allocation error, NULL on not found, and the non-null pointer if found.
*/
uint8_t *vmGetEnv(uint8_t *key, size_t size){

#ifdef WIN32
	uint16_t* keyWideChar = vm_string_convert_utf8_to_utf16_size(key, size);

	unsigned long requestedSize = GetEnvironmentVariableW(keyWideChar, NULL, 0);
	uint16_t* buffer = calloc(requestedSize + 1, sizeof(uint16_t));
	if(buffer == NULL){
		free(keyWideChar);
		return -1;
	}

	unsigned long returnValue = GetEnvironmentVariableW(keyWideChar, buffer, requestedSize);
	if(returnValue == 0){
		free(buffer);
		free(keyWideChar);

		if(GetLastError() == ERROR_ENVVAR_NOT_FOUND){
			return NULL;
		}

		return -1;
	}

	char* valueString = vm_string_convert_utf16_to_utf8(buffer);

	free(buffer);
	free(keyWideChar);

	return valueString;
#else
	char * keyString = malloc(size+1);
	if(keyString == NULL){
		return -1;
	}

	strncpy(keyString, key, size);
	keyString[size] = '\0';

	char* value = getenv(keyString);

	free(keyString);

	if(value == NULL)
		return NULL;

	size_t len = strlen(value);
	char * valueString = malloc(len + 1);
	strncpy(valueString, value, len + 1);
	
	return valueString;
#endif
}