// Optional Windows 11 shell command. All policy checks, scans and reviews
// happen in the signed-in user's installed Floppy instance.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <shobjidl.h>
#include <string>
#include <new>
#include <atomic>
#pragma comment(lib,"Shell32.lib")
#pragma comment(lib,"Ole32.lib")
#pragma comment(lib,"Shlwapi.lib")
#pragma comment(lib,"Uuid.lib")
static const GUID actionId={0x307cbf22,0x2290,0x46b2,{0x94,0x77,0xaa,0x93,0xca,0x03,0x26,0x51}};
static std::atomic<long> objects{0};

static HRESULT launch(IShellItemArray* items){
    DWORD count=0;
    if(!items||FAILED(items->GetCount(&count))||!count||count>20)return E_INVALIDARG;
    PWSTR raw=nullptr;
    HRESULT hr=SHGetKnownFolderPath(FOLDERID_LocalAppData,KF_FLAG_NO_PACKAGE_REDIRECTION,nullptr,&raw);
    if(FAILED(hr))return hr;
    std::wstring exe(raw);
    CoTaskMemFree(raw);
    exe+=L"\\Programs\\Floppy\\Floppy.exe";
    std::wstring args=L"\""+exe+L"\" --floppy-actions";
    for(DWORD i=0;i<count;++i){
        IShellItem* item=nullptr;
        hr=items->GetItemAt(i,&item);
        if(FAILED(hr))return hr;
        PWSTR path=nullptr;
        hr=item->GetDisplayName(SIGDN_FILESYSPATH,&path);
        item->Release();
        if(FAILED(hr))return hr;
        std::wstring file(path);
        CoTaskMemFree(path);
        if(file.size()<4||file[1]!=L':'||file[2]!=L'\\'||file.back()==L'\\'||
           file.find_first_of(L"\"\r\n")!=std::wstring::npos)return E_INVALIDARG;
        args+=L" \""+file+L"\"";
        if(args.size()>32000)return HRESULT_FROM_WIN32(ERROR_FILENAME_EXCED_RANGE);
    }
    STARTUPINFOW startup{};
    startup.cb=sizeof(startup);
    PROCESS_INFORMATION proc{};
    if(!CreateProcessW(exe.c_str(),args.data(),nullptr,nullptr,FALSE,0,nullptr,nullptr,&startup,&proc))
        return HRESULT_FROM_WIN32(GetLastError());
    CloseHandle(proc.hThread);
    CloseHandle(proc.hProcess);
    return S_OK;
}

class Command final : public IExplorerCommand {
    std::atomic<ULONG> refs{1};
public:
    Command(){++objects;}
    ~Command(){--objects;}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void** value) override{
        if(!value)return E_POINTER;
        *value=nullptr;
        if(iid!=IID_IUnknown&&iid!=IID_IExplorerCommand)return E_NOINTERFACE;
        *value=static_cast<IExplorerCommand*>(this);
        AddRef();
        return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override{return ++refs;}
    ULONG STDMETHODCALLTYPE Release() override{auto n=--refs;if(!n)delete this;return n;}
    HRESULT STDMETHODCALLTYPE GetTitle(IShellItemArray*,LPWSTR* value) override{return SHStrDupW(L"Floppy Quick Actions",value);}
    HRESULT STDMETHODCALLTYPE GetIcon(IShellItemArray*,LPWSTR* value) override{
        if(!value)return E_POINTER;
        *value=nullptr;
        PWSTR local=nullptr;
        HRESULT hr=SHGetKnownFolderPath(FOLDERID_LocalAppData,KF_FLAG_NO_PACKAGE_REDIRECTION,nullptr,&local);
        if(FAILED(hr))return hr;
        try{
            auto icon=std::wstring(local)+L"\\Programs\\Floppy\\Floppy.exe,0";
            hr=SHStrDupW(icon.c_str(),value);
        }catch(...){hr=E_OUTOFMEMORY;}
        CoTaskMemFree(local);
        return hr;
    }
    HRESULT STDMETHODCALLTYPE GetToolTip(IShellItemArray*,LPWSTR* value) override{return SHStrDupW(L"Review selected files in Floppy",value);}
    HRESULT STDMETHODCALLTYPE GetCanonicalName(GUID* value) override{*value=actionId;return S_OK;}
    HRESULT STDMETHODCALLTYPE GetState(IShellItemArray* items,BOOL,EXPCMDSTATE* state) override{
        if(!state)return E_POINTER;
        *state=ECS_HIDDEN;
        DWORD count=0;
        SFGAOF attrs=0;
        if(items&&SUCCEEDED(items->GetCount(&count))&&count>0&&count<=20&&
           SUCCEEDED(items->GetAttributes(SIATTRIBFLAGS_AND,SFGAO_FILESYSTEM,&attrs))&&
           (attrs&SFGAO_FILESYSTEM))*state=ECS_ENABLED;
        return S_OK;
    }
    HRESULT STDMETHODCALLTYPE Invoke(IShellItemArray* items,IBindCtx*) override{
        try{return launch(items);}catch(...){return E_OUTOFMEMORY;}
    }
    HRESULT STDMETHODCALLTYPE GetFlags(EXPCMDFLAGS* flags) override{*flags=ECF_DEFAULT;return S_OK;}
    HRESULT STDMETHODCALLTYPE EnumSubCommands(IEnumExplorerCommand** commands) override{*commands=nullptr;return E_NOTIMPL;}
};
class Factory final : public IClassFactory {
    std::atomic<ULONG> refs{1};
public:
    Factory(){++objects;}
    ~Factory(){--objects;}
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid,void** value) override{
        if(!value)return E_POINTER;
        *value=nullptr;
        if(iid!=IID_IUnknown&&iid!=IID_IClassFactory)return E_NOINTERFACE;
        *value=static_cast<IClassFactory*>(this);AddRef();return S_OK;
    }
    ULONG STDMETHODCALLTYPE AddRef() override{return ++refs;}
    ULONG STDMETHODCALLTYPE Release() override{auto n=--refs;if(!n)delete this;return n;}
    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* outer,REFIID iid,void** value) override{
        if(outer)return CLASS_E_NOAGGREGATION;
        auto instance=new(std::nothrow) Command();
        if(!instance)return E_OUTOFMEMORY;
        auto result=instance->QueryInterface(iid,value);
        instance->Release();return result;
    }
    HRESULT STDMETHODCALLTYPE LockServer(BOOL lock) override{objects+=lock?1:-1;return S_OK;}
};
STDAPI DllGetClassObject(REFCLSID id,REFIID iid,void** value){
    if(id!=actionId)return CLASS_E_CLASSNOTAVAILABLE;
    auto factory=new(std::nothrow) Factory();
    if(!factory)return E_OUTOFMEMORY;
    auto result=factory->QueryInterface(iid,value);
    factory->Release();return result;
}
STDAPI DllCanUnloadNow(){return objects==0?S_OK:S_FALSE;}
