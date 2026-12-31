// Standalone Windows SDK qualification tool. No customer credentials, arbitrary roots,
// migration or network access. The only revision is generated in memory for this run.
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winternl.h>
#ifdef __MINGW32__
// Only an opaque pointer is passed through the SDK callback structures.
typedef struct _CORRELATION_VECTOR CORRELATION_VECTOR, *PCORRELATION_VECTOR;
#endif
#include <cfapi.h>
#include <shlobj.h>
#include <atomic>
#include <array>
#include <chrono>
#include <algorithm>
#include <mutex>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <stdexcept>
#include <string>
#include <vector>
#pragma comment(lib,"CldApi.lib")
#pragma comment(lib,"Shell32.lib")
#pragma comment(lib,"Ole32.lib")
namespace fs = std::filesystem;
constexpr char revision[] = "floppy-probe/account/document/revision-1";
static std::vector<unsigned char> content(4 * 1024 * 1024);
static std::atomic<unsigned long long> transferred{0}, cancelled{0};
static std::atomic<bool> stopping{false};
static void require(HRESULT hr) {
    if (FAILED(hr)) throw std::runtime_error("Cloud Files operation failed: " + std::to_string(hr));
}
// A request may span many transfers. Cancel only the matching operation,
// then stop before the next bounded range. No disk or network I/O under lock.
struct Request {
    CF_REQUEST_KEY request;
    CF_TRANSFER_KEY transfer;
    bool used=false, abort=false;
};
static std::array<Request,64> requests{};
static std::mutex guard;
static void CALLBACK cancel(const CF_CALLBACK_INFO* info, const CF_CALLBACK_PARAMETERS*) {
    std::lock_guard<std::mutex> lock(guard);
    for(auto& r:requests) if(r.used &&
        !memcmp(&r.transfer,&info->TransferKey,sizeof(r.transfer)) &&
        !memcmp(&r.request,&info->RequestKey,sizeof(r.request))) r.abort=true;
    ++cancelled;
}
static void CALLBACK fetch(const CF_CALLBACK_INFO* info, const CF_CALLBACK_PARAMETERS* params) {
    Request* r=nullptr;
    {
        std::lock_guard<std::mutex> lock(guard);
        for(auto& entry:requests) if(!entry.used){
            entry={info->RequestKey,info->TransferKey,true,false};
            r=&entry;
            break;
        }
    }
    CF_OPERATION_INFO operation{};
    operation.StructSize = sizeof(operation);
    operation.Type = CF_OPERATION_TYPE_TRANSFER_DATA;
    operation.ConnectionKey = info->ConnectionKey;
    operation.TransferKey = info->TransferKey;
    operation.RequestKey = info->RequestKey;
    CF_OPERATION_PARAMETERS body{};
    body.ParamSize = FIELD_OFFSET(CF_OPERATION_PARAMETERS, TransferData) + sizeof(body.TransferData);
    auto& data = body.TransferData;
    data.Offset = params->FetchData.RequiredFileOffset;
    data.Length = params->FetchData.RequiredLength;
    auto at = data.Offset.QuadPart, size = data.Length.QuadPart;
    bool valid = r && info->FileIdentity && info->FileIdentityLength == sizeof(revision) &&
        !memcmp(revision,info->FileIdentity,sizeof(revision)) &&
        at >= 0 && size > 0 && at <= static_cast<LONGLONG>(content.size())-size;
    do {
        {
            std::lock_guard<std::mutex> lock(guard);
            if(r && r->abort) break;
        }
        data.Offset.QuadPart=at;
        data.Length.QuadPart=size;
        if(valid && !stopping) {
            if(size>256*1024) data.Length.QuadPart=256*1024;
            data.Buffer=content.data()+at;
            data.CompletionStatus=0;
        } else {
            data.Buffer=nullptr;
            data.CompletionStatus=static_cast<NTSTATUS>(0xC0000001L);
        }
        if(FAILED(CfExecute(&operation,&body)) || !data.Buffer) break;
        transferred+=data.Length.QuadPart;
        at+=data.Length.QuadPart;
        size-=data.Length.QuadPart;
    } while(size>0);
    std::lock_guard<std::mutex> lock(guard);
    if(r)r->used=false;
}
struct ReadHandle {
    HANDLE file;
    explicit ReadHandle(const fs::path& path) {
        file=CreateFileW(path.c_str(),GENERIC_READ|FILE_WRITE_ATTRIBUTES,
            FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,FILE_FLAG_RANDOM_ACCESS,nullptr);
        if(file==INVALID_HANDLE_VALUE)throw std::runtime_error("Cannot open placeholder");
    }
    ~ReadHandle(){CloseHandle(file);}
    void compare(DWORD offset,DWORD length){
        LARGE_INTEGER pos{};
        pos.QuadPart=offset;
        std::vector<unsigned char> bytes(length);
        DWORD n=0;
        if(!SetFilePointerEx(file,pos,nullptr,FILE_BEGIN) ||
           !ReadFile(file,bytes.data(),length,&n,nullptr) || n!=length ||
           !std::equal(bytes.begin(),bytes.end(),content.begin()+offset))
           throw std::runtime_error("Range or pinned content did not match the fixture");
    }
};
struct Placeholder {
    LONGLONG id;
    CF_PIN_STATE pin;
    CF_IN_SYNC_STATE sync;
    LONGLONG modified;
    bool clean() const {
        return sync==CF_IN_SYNC_STATE_IN_SYNC && modified==0;
    }
};
static Placeholder inspect(HANDLE handle){
    alignas(CF_PLACEHOLDER_STANDARD_INFO) BYTE buf[sizeof(CF_PLACEHOLDER_STANDARD_INFO)+sizeof(revision)]{};
    require(CfGetPlaceholderInfo(handle,CF_PLACEHOLDER_INFO_STANDARD,buf,sizeof(buf),nullptr));
    const auto& item=*reinterpret_cast<const CF_PLACEHOLDER_STANDARD_INFO*>(buf);
    if(item.FileIdentityLength!=sizeof(revision) || memcmp(item.FileIdentity,revision,sizeof(revision)))
        throw std::runtime_error("Placeholder identity changed");
    return {item.FileId.QuadPart,item.PinState,item.InSyncState,item.ModifiedDataSize.QuadPart};
}
// Unpin is a distinct, deliberate step. The eviction path never clears a pin.
static bool releaseClean(const fs::path& path,LONGLONG id){
    HANDLE exclusive=nullptr;
    require(CfOpenFileWithOplock(path.c_str(),CF_OPEN_FILE_FLAG_EXCLUSIVE|CF_OPEN_FILE_FLAG_WRITE_ACCESS,&exclusive));
    struct ScopedClose{HANDLE h; ~ScopedClose(){CfCloseHandle(h);}} close{exclusive};
    const auto item=inspect(exclusive);
    if(item.id!=id || !item.clean() || item.pin!=CF_PIN_STATE_UNPINNED) return false;
    LARGE_INTEGER zero{},end{};
    end.QuadPart=-1;
    require(CfDehydratePlaceholder(exclusive,zero,end,CF_DEHYDRATE_FLAG_NONE,nullptr));
    return true;
}
// Edit only the previously verified disposable placeholder. Check for changes
// and links under the same exclusive handle before writing a single block.
static void dirtyEdit(const fs::path& path,LONGLONG id){
    HANDLE h=CreateFileW(path.c_str(),GENERIC_READ|GENERIC_WRITE,0,nullptr,OPEN_EXISTING,FILE_FLAG_WRITE_THROUGH,nullptr);
    if(h==INVALID_HANDLE_VALUE) throw std::runtime_error("Cannot open generated file exclusively");
    struct Close{HANDLE h; ~Close(){CloseHandle(h);}} close{h};
    const auto item=inspect(h);
    BY_HANDLE_FILE_INFORMATION details{};
    if(item.id!=id || !item.clean() || item.pin!=CF_PIN_STATE_UNPINNED ||
       !GetFileInformationByHandle(h,&details) || details.nNumberOfLinks!=1 ||
       details.nFileSizeHigh || details.nFileSizeLow!=content.size())
        throw std::runtime_error("The generated file changed before the edit test");
    std::vector<unsigned char> bytes(content.size());
    DWORD n=0;
    if(!ReadFile(h,bytes.data(),static_cast<DWORD>(bytes.size()),&n,nullptr) || n!=bytes.size() || bytes!=content)
        throw std::runtime_error("Generated bytes were modified");
    LARGE_INTEGER zero{};
    std::fill_n(bytes.begin(),4096,0x7a);
    if(!SetFilePointerEx(h,zero,nullptr,FILE_BEGIN) ||
       !WriteFile(h,bytes.data(),4096,&n,nullptr) || n!=4096 || !FlushFileBuffers(h))
        throw std::runtime_error("Failed to flush test edit");
}
static void verifyEdited(const fs::path& path){
    ReadHandle edited(path);
    std::vector<unsigned char> saved(content.size());
    DWORD n=0;
    auto expected=content;
    std::fill_n(expected.begin(),4096,0x7a);
    if(!ReadFile(edited.file,saved.data(),static_cast<DWORD>(saved.size()),&n,nullptr) ||
        n!=saved.size() || saved!=expected) throw std::runtime_error("Offline edit mismatch");
}
int wmain(int argc,wchar_t** argv) {
    if (argc!=2 || wcscmp(argv[1],L"--disposable-probe")) return 2;
    PWSTR local=nullptr;
    if (FAILED(SHGetKnownFolderPath(FOLDERID_LocalAppData,0,nullptr,&local))) return 2;
    GUID guid{};
    wchar_t name[64]{};
    if (FAILED(CoCreateGuid(&guid)) || !StringFromGUID2(guid,name,64)) return 2;
    fs::path root=fs::path(local)/L"Floppy"/(std::wstring(L"Probe-")+name);
    CoTaskMemFree(local);
    bool registered=false, connected=false;
    CF_CONNECTION_KEY key{};
    int result=1;
    try {
        if (!fs::create_directories(root)) throw std::runtime_error("Probe path occupied");
        std::wprintf(L"Private fixture: %ls\n",root.c_str());
        for(size_t i=0;i<content.size();++i) content[i]=static_cast<unsigned char>((i*31+i/117)%251);
        CF_SYNC_REGISTRATION reg{};
        reg.StructSize=sizeof(reg);
        reg.ProviderName=L"Floppy qualification";
        reg.ProviderVersion=L"1.1";
        reg.ProviderId=guid;
        reg.SyncRootIdentity=&guid;
        reg.SyncRootIdentityLength=sizeof(guid);
        CF_SYNC_POLICIES policies{};
        policies.StructSize=sizeof(policies);
        policies.Hydration.Primary=CF_HYDRATION_POLICY_PARTIAL;
        policies.Population.Primary=CF_POPULATION_POLICY_ALWAYS_FULL;
        policies.InSync=CF_INSYNC_POLICY_TRACK_FILE_ALL;
        require(CfRegisterSyncRoot(root.c_str(),&reg,&policies,CF_REGISTER_FLAG_NONE));
        registered=true;
        const CF_CALLBACK_REGISTRATION callbacks[]={
            {CF_CALLBACK_TYPE_FETCH_DATA,fetch},
            {CF_CALLBACK_TYPE_CANCEL_FETCH_DATA,cancel},
            CF_CALLBACK_REGISTRATION_END
        };
        require(CfConnectSyncRoot(root.c_str(),callbacks,nullptr,CF_CONNECT_FLAG_NONE,&key));
        connected=true;
        CF_PLACEHOLDER_CREATE_INFO item{};
        item.RelativeFileName=L"Generated.bin";
        item.FileIdentity=revision;
        item.FileIdentityLength=sizeof(revision);
        item.FsMetadata.BasicInfo.FileAttributes=FILE_ATTRIBUTE_NORMAL;
        item.FsMetadata.FileSize.QuadPart=content.size();
        item.Flags=CF_PLACEHOLDER_CREATE_FLAG_MARK_IN_SYNC;
        DWORD count=0;
        require(CfCreatePlaceholders(root.c_str(),&item,1,CF_CREATE_FLAG_NONE,&count));
        require(item.Result);
        if(count!=1 || fs::file_size(root/item.RelativeFileName)!=content.size() || transferred!=0)
            throw std::runtime_error("Metadata read fetched bytes or returned wrong size");
        auto path=root/item.RelativeFileName;
        std::array<double,100> timings{};
        DWORD length=static_cast<DWORD>(content.size());
        LONGLONG fileId=0;
        {
            ReadHandle f(path);
            for(DWORD i=0;i<100;++i){
                auto start=std::chrono::steady_clock::now();
                f.compare(((i*7919u+13u)%1024)*4096,4096);
                timings[i]=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start).count();
            }
            require(CfSetPinState(f.file,CF_PIN_STATE_PINNED,CF_SET_PIN_FLAG_NONE,nullptr));
            f.compare(0,length);
            const auto pinned=inspect(f.file);
            if(!pinned.clean() || pinned.pin!=CF_PIN_STATE_PINNED) throw std::runtime_error("Pin status unavailable");
            fileId=pinned.id;
        }
        require(CfDisconnectSyncRoot(key));
        connected=false;
        { ReadHandle offline(path); offline.compare(0,length); }
        require(CfConnectSyncRoot(root.c_str(),callbacks,nullptr,CF_CONNECT_FLAG_NONE,&key));
        connected=true;
        if(releaseClean(path,fileId)) throw std::runtime_error("Released a pin");
        {
            ReadHandle f(path);
            const auto pinned=inspect(f.file);
            if(!pinned.clean() || pinned.id!=fileId || pinned.pin!=CF_PIN_STATE_PINNED)
                throw std::runtime_error("Pinned version changed before unpin");
            require(CfSetPinState(f.file,CF_PIN_STATE_UNPINNED,CF_SET_PIN_FLAG_NONE,nullptr));
        }
        if(!releaseClean(path,fileId)) throw std::runtime_error("Clean eviction refused");
        auto before=transferred.load();
        { ReadHandle reopened(path); reopened.compare(0,length); }
        if(before==transferred.load())throw std::runtime_error("Reopen did not exercise hydration");
        dirtyEdit(path,fileId);
        {
            ReadHandle edited(path);
            const auto state=inspect(edited.file);
            if(state.id!=fileId || state.sync!=CF_IN_SYNC_STATE_NOT_IN_SYNC || state.modified<=0)
                throw std::runtime_error("Windows did not report the generated edit");
        }
        if(releaseClean(path,fileId)) throw std::runtime_error("Released a dirty edit");
        require(CfDisconnectSyncRoot(key));
        connected=false;
        verifyEdited(path);
        const fs::path copy=root.parent_path()/(std::wstring(L"Recovered-")+name+L".bin");
        if(!CopyFileW(path.c_str(),copy.c_str(),TRUE)) throw std::runtime_error("Offline export failed");
        verifyEdited(copy);
        std::wprintf(L"Dirty eviction refused. Verified offline recovery at %ls\n",copy.c_str());
        std::sort(timings.begin(),timings.end());
        std::wprintf(L"Verified %lu offline bytes, 100 seeks p95 %.3f ms, callback bytes %llu, cancellations %llu\n",
                     length,timings[94],transferred.load(),cancelled.load());
        result=0;
    } catch (const std::exception& e) { std::fprintf(stderr,"%s\n",e.what()); }
    stopping=true;
    if (connected && FAILED(CfDisconnectSyncRoot(key))) return 3;
    if (registered && FAILED(CfUnregisterSyncRoot(root.c_str()))) return 3;
    // Leave the unregistered fixture for inspection, including any concurrent edits.
    std::wprintf(L"Unregistered fixture retained at %ls\n",root.c_str());
    return result;
}
