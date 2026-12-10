#include <cstdlib>
#include <new>

extern "C" __declspec(dllexport) void *coverageDllMalloc()
{
    return std::malloc(128);
}

extern "C" __declspec(dllexport) void coverageDllFree(void *ptr)
{
    std::free(ptr);
}

extern "C" __declspec(dllexport) void *coverageDllNew()
{
    return new char[128];
}

extern "C" __declspec(dllexport) void coverageDllDelete(void *ptr)
{
    delete[] static_cast<char *>(ptr);
}

static void *early = std::malloc(128);
extern "C" __declspec(dllexport) void *coverageDllEarly()
{
    return early;
}
