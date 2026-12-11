#include <stdlib.h>
#include <stdint.h>
#include <string.h>

#ifdef _WIN32
#include "pharovm/stringUtilities.h"
#include <windows.h>
#endif

/*
  Receives the key as a uint8_t array that is not 0 terminated. 
  It returns a new allocated string zero terminated. With the value. It is the caller responsability to free it.
  Return (uint8_t *)-1 on allocation/system error, NULL on not found, and the non-null pointer if found.
*/
uint8_t *vmGetEnv(uint8_t *key, size_t size){

#ifdef _WIN32
	uint16_t* keyWideChar = vm_string_convert_utf8_to_utf16_size((const char *)key, size);
	if(keyWideChar == NULL){
		return (uint8_t *)-1;
	}

	SetLastError(0);
	unsigned long requestedSize = GetEnvironmentVariableW(keyWideChar, NULL, 0);
	if(requestedSize == 0){
		DWORD err = GetLastError();
		free(keyWideChar);
		if(err == ERROR_ENVVAR_NOT_FOUND){
			return NULL;
		}
		return (uint8_t *)-1;
	}

	uint16_t* buffer = calloc(requestedSize + 1, sizeof(uint16_t));
	if(buffer == NULL){
		free(keyWideChar);
		return (uint8_t *)-1;
	}

	SetLastError(0);
	unsigned long returnValue = GetEnvironmentVariableW(keyWideChar, buffer, requestedSize);
	if(returnValue == 0){
		DWORD err = GetLastError();
		if(err != 0){
			free(buffer);
			free(keyWideChar);
			if(err == ERROR_ENVVAR_NOT_FOUND){
				return NULL;
			}
			return (uint8_t *)-1;
		}
		/* An existing environment variable with an empty value returns 0 with GetLastError() == 0. */
	}

	char* valueString = vm_string_convert_utf16_to_utf8(buffer);

	free(buffer);
	free(keyWideChar);

	if(valueString == NULL){
		return (uint8_t *)-1;
	}

	return (uint8_t *)valueString;
#else
	char * keyString = malloc(size + 1);
	if(keyString == NULL){
		return (uint8_t *)-1;
	}

	if(size > 0){
		memcpy(keyString, key, size);
	}
	keyString[size] = '\0';

	char* value = getenv(keyString);

	free(keyString);

	if(value == NULL)
		return NULL;

	size_t len = strlen(value);
	char * valueString = malloc(len + 1);
	if(valueString == NULL){
		return (uint8_t *)-1;
	}
	memcpy(valueString, value, len + 1);
	
	return (uint8_t *)valueString;
#endif
}
