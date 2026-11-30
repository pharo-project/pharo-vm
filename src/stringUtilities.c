#include "pharovm/stringUtilities.h"

void
vm_string_append_into(char *dest, const char *source, size_t destBufferSize)
{
    if(destBufferSize == 0)
        return;

    size_t destSize = strlen(dest);
    size_t destIndex = destSize;

    for(destIndex = destSize; (destIndex < destBufferSize - 1) && (*source != 0); ++destIndex)
        dest[destIndex] = *(source++);
    dest[destIndex] = 0;
}

char*
vm_string_concat(const char *first, const char *second)
{
    size_t firstSize = first ? strlen(first) : 0;
    size_t secondSize = second ? strlen(second) : 0;

    char *buffer = malloc(firstSize + secondSize + 1);
    if(!buffer)
        return NULL;
    if(firstSize > 0)
        memcpy(buffer, first, firstSize);
    if(secondSize > 0)
        memcpy(buffer + firstSize, second, secondSize);
    buffer[firstSize + secondSize] = 0;

    return buffer;
}

#ifdef _WIN32
#   include <windows.h>

uint16_t*
vm_string_convert_utf8_to_utf16(const char *utf8String)
{
    if(!utf8String)
        return NULL;
    size_t stringLength = strlen(utf8String);
	return vm_string_convert_utf8_to_utf16_size(utf8String, stringLength);
}

uint16_t*
vm_string_convert_utf8_to_utf16_size(const char *utf8String, size_t stringLength)
{
    int requiredBufferSize = MultiByteToWideChar(CP_UTF8, 0, utf8String, stringLength, NULL, 0);
    WCHAR *utf16String = (WCHAR*)calloc(requiredBufferSize + 1, 2);
    if(!utf16String)
        return NULL;
    MultiByteToWideChar(CP_UTF8, 0, utf8String, stringLength, utf16String, requiredBufferSize + 1);
    return utf16String;
}


char*
vm_string_convert_utf16_to_utf8(const uint16_t *utf16String)
{
    if(!utf16String)
        return NULL;
    size_t stringLength = lstrlenW(utf16String);
    int requiredBufferSize = WideCharToMultiByte(CP_UTF8, 0, utf16String, stringLength, NULL, 0, NULL, FALSE);
    char *utf8String = (char*)calloc(requiredBufferSize + 1, 1);
    if(!utf8String)
        return NULL;
    WideCharToMultiByte(CP_UTF8, 0, utf16String, stringLength, utf8String, requiredBufferSize + 1, NULL, FALSE);
    return utf8String;
}

#endif //_WIN32
