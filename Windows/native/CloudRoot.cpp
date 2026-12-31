#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <bcrypt.h>
#include <memory>
#pragma comment(lib,"Bcrypt.lib")
#include <winternl.h>
#ifdef __MINGW32__
// Only an opaque pointer is passed through the SDK callback structures.
typedef struct _CORRELATION_VECTOR CORRELATION_VECTOR, *PCORRELATION_VECTOR;
#endif
#include <algorithm>
#include <array>
#include <atomic>
#include <cfapi.h>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <mutex>
#include <shlobj.h>
#include <stdexcept>
#include <string>
#include <vector>
#pragma comment(lib, "CldApi.lib")
#pragma comment(lib, "Shell32.lib")
#pragma comment(lib, "Ole32.lib")
namespace fs = std::filesystem;
// Private pipe protocol. Only opaque revision keys and validated
// relative paths cross into this process. Provider credentials stay in
// the app broker.
#include <condition_variable>
#include <fcntl.h>
#include <io.h>
#include <iostream>
#include <map>
#include <sstream>
#include <thread>
static fs::path root;
static std::string owner;
static LONGLONG rootID;
static std::mutex output, guard;
static std::condition_variable changed;
static std::atomic<bool> stopping{false};
static std::atomic<unsigned long long> sequence{0};
static bool previews = false;
static void require(HRESULT hr) {
  if (FAILED(hr))
    throw std::runtime_error(std::to_string(hr));
}
static void expect(bool ok) {
  if (!ok)
    throw std::runtime_error("identity");
}
static void send(const std::string &line) {
  std::lock_guard<std::mutex> l(output);
  std::cout << line << std::endl;
}
static bool key(const std::string &s) {
  return s.size() == 64 &&
         s.find_first_not_of("0123456789abcdef") == std::string::npos;
}
static std::string decode(const std::string &s) {
  expect(!(s.size() % 2) && s.size() <= 2 * 1024 * 1024);
  auto digit = [](char c) {
    if (c >= '0' && c <= '9')
      return c - '0';
    expect(c >= 'a' && c <= 'f');
    return c - 'a' + 10;
  };
  std::string b(s.size() / 2, 0);
  for (size_t i = 0; i < b.size(); ++i)
    b[i] = char(digit(s[i * 2]) * 16 + digit(s[i * 2 + 1]));
  return b;
}
struct Request {
  CF_TRANSFER_KEY transfer;
  CF_REQUEST_KEY request;
  bool cancelled = false, done = false;
  std::string data;
};
static std::map<unsigned long long, Request *> pending;
static void CALLBACK closed(const CF_CALLBACK_INFO *info,
                            const CF_CALLBACK_PARAMETERS *params) {
  if (stopping || !info->FileIdentity || info->FileIdentityLength != 64 ||
      (info->ProcessInfo &&
       info->ProcessInfo->ProcessId == GetCurrentProcessId()))
    return;
  std::string id(static_cast<const char *>(info->FileIdentity), 64);
  if (key(id))
    send("change " + id +
         ((params->CloseCompletion.Flags &
           CF_CALLBACK_CLOSE_COMPLETION_FLAG_DELETED)
              ? " 1"
              : " 0"));
}
static void CALLBACK cancel(const CF_CALLBACK_INFO *info,
                            const CF_CALLBACK_PARAMETERS *) {
  std::lock_guard<std::mutex> l(guard);
  for (auto &entry : pending) {
    auto &r = *entry.second;
    if (!memcmp(&info->TransferKey, &r.transfer, sizeof(r.transfer)) &&
        !memcmp(&info->RequestKey, &r.request, sizeof(r.request)))
      r.cancelled = true;
  }
  changed.notify_all();
}
static void CALLBACK fetch(const CF_CALLBACK_INFO *i,
                           const CF_CALLBACK_PARAMETERS *params) {
  CF_OPERATION_INFO op{};
  op.StructSize = sizeof(op);
  op.Type = CF_OPERATION_TYPE_TRANSFER_DATA;
  op.ConnectionKey = i->ConnectionKey;
  op.TransferKey = i->TransferKey;
  op.RequestKey = i->RequestKey;
  CF_OPERATION_PARAMETERS args{};
  args.ParamSize = FIELD_OFFSET(CF_OPERATION_PARAMETERS, TransferData) +
                   sizeof(args.TransferData);
  auto &d = args.TransferData;
  auto at = params->FetchData.RequiredFileOffset.QuadPart,
       left = params->FetchData.RequiredLength.QuadPart;
  Request r{i->TransferKey, i->RequestKey, false, false, {}};
  bool valid = i->SyncRootIdentityLength == owner.size() &&
               i->SyncRootIdentity &&
               !memcmp(owner.data(), i->SyncRootIdentity, owner.size()) &&
               i->FileIdentityLength == 64 && i->FileIdentity && at >= 0 &&
               left > 0 && left <= i->FileSize.QuadPart - at;
  std::string id =
      valid ? std::string(static_cast<const char *>(i->FileIdentity), 64) : "";
  if (!previews && i->ProcessInfo && i->ProcessInfo->ImagePath &&
      !(params->FetchData.Flags &
        CF_CALLBACK_FETCH_DATA_FLAG_EXPLICIT_HYDRATION)) {
    auto name = fs::path(i->ProcessInfo->ImagePath).filename().wstring();
    for (auto p : {L"SearchIndexer.exe", L"SearchProtocolHost.exe",
                   L"SearchFilterHost.exe", L"dllhost.exe", L"prevhost.exe"})
      if (!_wcsicmp(name.c_str(), p))
        valid = false;
  }
  LARGE_INTEGER completed{};
  while (left > 0) {
    auto n = std::min<LONGLONG>(left, 1024 * 1024);
    auto serial = ++sequence;
    std::unique_lock<std::mutex> lock(guard);
    r.data.clear();
    r.done = false;
    if (valid && key(id) && !stopping && pending.size() < 16) {
      pending[serial] = &r;
      send("fetch " + std::to_string(serial) + " " + id + " " +
           std::to_string(at) + " " + std::to_string(n));
      changed.wait_for(lock, std::chrono::seconds(42),
                       [&] { return stopping || r.cancelled || r.done; });
      pending.erase(serial);
    }
    if (r.cancelled)
      return;
    bool ok = !stopping && r.done && r.data.size() == static_cast<size_t>(n);
    lock.unlock();
    d.Offset.QuadPart = at;
    d.Length.QuadPart = ok ? n : left;
    d.Buffer = ok ? r.data.data() : nullptr;
    d.CompletionStatus = ok ? 0 : static_cast<NTSTATUS>(0xC000CF00L);
    if (FAILED(CfExecute(&op, &args)) || !ok)
      return;
    completed.QuadPart += n;
    CfReportProviderProgress(i->ConnectionKey, i->TransferKey,
                             params->FetchData.RequiredLength, completed);
    at += n;
    left -= n;
  }
}
struct Handle {
  HANDLE h = INVALID_HANDLE_VALUE;
  bool oplock = false;
  ~Handle() {
    if (oplock)
      CfCloseHandle(h);
    else if (h != INVALID_HANDLE_VALUE)
      CloseHandle(h);
  }
};
// Hold each ancestor against rename until the final file handle closes.
// Never follow a directory junction, alternate stream, or shell namespace.
static fs::path checkedPath(const std::string &text, bool create,
                            std::vector<std::unique_ptr<Handle>>& parents) {
  expect(!text.empty() && text.size()<=3000 && text.front()!='/' && text.back()!='/');
  fs::path path=root;
  for (size_t i=0;;) {
    auto slash=text.find('/',i);
    auto part=text.substr(i,slash-i);
    expect(!part.empty() && part.size()<=255 && part.back()!=' ' && part.back()!='.' &&
      part.find_first_of("\\:*?\"<>|")==std::string::npos);
    for(unsigned char ch:part) expect(ch>=32);
    auto name=fs::u8path(part);
    expect(name==name.filename() && !name.is_absolute());
    auto base=name.wstring().substr(0,name.wstring().find(L'.'));
    for(auto &ch:base)ch=towupper(ch);
    expect(base!=L"CON" && base!=L"NUL" && base!=L"AUX" && base!=L"PRN" &&
           !((base.rfind(L"COM",0)==0 || base.rfind(L"LPT",0)==0) && base.size()==4 &&
              std::wstring(L"0123456789\u00b9\u00b2\u00b3").find(base.back())!=std::wstring::npos));
    path/=name;
    if(slash==std::string::npos) return path;
    if(create && !CreateDirectoryW(path.c_str(),nullptr))expect(GetLastError()==ERROR_ALREADY_EXISTS);
    auto h=std::make_unique<Handle>();
    h->h=CreateFileW(path.c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE,
      nullptr,OPEN_EXISTING,FILE_FLAG_BACKUP_SEMANTICS|FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
    FILE_ATTRIBUTE_TAG_INFO info{};
    expect(GetFileInformationByHandleEx(h->h,FileAttributeTagInfo,&info,sizeof(info)) &&
      (info.FileAttributes&FILE_ATTRIBUTE_DIRECTORY) && !(info.FileAttributes&FILE_ATTRIBUTE_REPARSE_POINT));
    parents.emplace_back(std::move(h));
    i=slash+1;
  }
}

struct Digest {
  BCRYPT_ALG_HANDLE algorithm=nullptr;
  BCRYPT_HASH_HANDLE hash=nullptr;
  ~Digest(){ if(hash) BCryptDestroyHash(hash); if(algorithm) BCryptCloseAlgorithmProvider(algorithm,0); }
  void begin(){
    expect(BCryptOpenAlgorithmProvider(&algorithm,BCRYPT_SHA256_ALGORITHM,nullptr,0)==0);
    expect(BCryptCreateHash(algorithm,&hash,nullptr,0,nullptr,0,0)==0);
  }
  void verify(const std::string &expected){
    BYTE result[32];
    expect(BCryptFinishHash(hash,result,sizeof(result),0)==0);
    expect(expected.size()==sizeof(result) && !memcmp(expected.data(),result,sizeof(result)));
  }
};
static void versionCopy(HANDLE input, bool create, const std::string &token,
                        const std::string &next) {
  BY_HANDLE_FILE_INFORMATION info{};
  expect(GetFileInformationByHandle(input,&info) && info.nNumberOfLinks==1 && key(token));
  LARGE_INTEGER length{};
  expect(GetFileSizeEx(input,&length) && length.QuadPart>0);
  Handle target;
  Digest digest;
  if(create){
    ULARGE_INTEGER available{};
    expect(GetDiskFreeSpaceExW(root.parent_path().c_str(),&available,nullptr,nullptr) &&
           available.QuadPart>=(ULONGLONG)length.QuadPart+1024ULL*1024ULL*1024ULL);
    target.h=CreateFileW((root.parent_path()/("Edit-"+token+".part")).c_str(),
      GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL|FILE_FLAG_WRITE_THROUGH,nullptr);
    expect(target.h!=INVALID_HANDLE_VALUE);
  }else{
    expect(next.empty() || key(next));
    digest.begin();
  }
  std::vector<BYTE> bytes(1024*1024);
  for(LONGLONG offset=0;offset<length.QuadPart;){
    DWORD read=0,written=0;
    expect(ReadFile(input,bytes.data(),static_cast<DWORD>(bytes.size()),&read,nullptr) && read);
    if(create)expect(WriteFile(target.h,bytes.data(),read,&written,nullptr) && written==read);
    else expect(BCryptHashData(digest.hash,bytes.data(),read,0)==0);
    offset+=read;
    expect(offset<=length.QuadPart);
  }
  if(create)expect(FlushFileBuffers(target.h));
  else{
    digest.verify(decode(token));
    if(next.empty()) return; // Read-only full pin verification
    // No writer or replacement can enter between the comparison and rebind.
    require(CfUpdatePlaceholder(input,nullptr,next.data(),64,nullptr,0,
      CF_UPDATE_FLAG_MARK_IN_SYNC,nullptr,nullptr));
  }
}
static void command(const std::string &line) {
  std::istringstream in(line);
  std::string action, id, encoded;
  LONGLONG size = 0, expected = 0;
  expect(bool(in >> action >> id >> encoded >> size >> expected));
  expect(key(id) && size > 0);
  auto text = decode(encoded);
  std::vector<std::unique_ptr<Handle>> parents;
  auto path = checkedPath(text,action=="add",parents);
  auto name=path.filename();
  const bool edit=action=="snapshot" || action=="commit" || action=="verify";
  if (action == "add" && !expected && !fs::exists(path)) {
    CF_PLACEHOLDER_CREATE_INFO item{};
    item.RelativeFileName = name.c_str();
    item.FileIdentity = id.data();
    item.FileIdentityLength = 64;
    item.FsMetadata.BasicInfo.FileAttributes = FILE_ATTRIBUTE_NORMAL;
    item.FsMetadata.FileSize.QuadPart = size;
    item.Flags = CF_PLACEHOLDER_CREATE_FLAG_MARK_IN_SYNC;
    DWORD count = 0;
    require(CfCreatePlaceholders(path.parent_path().c_str(), &item, 1, CF_CREATE_FLAG_NONE,
                                 &count));
    require(item.Result);
    expect(count == 1);
  }
  Handle file;
  if (action == "release") {
    require(CfOpenFileWithOplock(
        path.c_str(),
        CF_OPEN_FILE_FLAG_EXCLUSIVE | CF_OPEN_FILE_FLAG_WRITE_ACCESS, &file.h));
    file.oplock = true;
  } else {
    file.h = CreateFileW(path.c_str(),
                         FILE_READ_ATTRIBUTES | FILE_WRITE_ATTRIBUTES |
                             ((action == "pin" || edit) ? GENERIC_READ : 0),
                         edit ? FILE_SHARE_READ : (FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                         nullptr, OPEN_EXISTING, edit ? FILE_FLAG_SEQUENTIAL_SCAN : FILE_FLAG_OPEN_REPARSE_POINT,
                         nullptr);
    expect(file.h != INVALID_HANDLE_VALUE);
  }
  alignas(CF_PLACEHOLDER_STANDARD_INFO)
      BYTE buf[sizeof(CF_PLACEHOLDER_STANDARD_INFO) + 64]{};
  auto &info = *reinterpret_cast<CF_PLACEHOLDER_STANDARD_INFO *>(buf);
  auto inspect = [&]() {
    require(CfGetPlaceholderInfo(file.h, CF_PLACEHOLDER_INFO_STANDARD, buf,
                                 sizeof(buf), nullptr));
    expect(info.SyncRootFileId.QuadPart==rootID && (!expected || info.FileId.QuadPart == expected));
    expect(info.FileIdentityLength == 64 &&
           !memcmp(id.data(), info.FileIdentity, 64));
    return info.InSyncState == CF_IN_SYNC_STATE_IN_SYNC &&
           info.ModifiedDataSize.QuadPart == 0;
  };
  bool clean = inspect();
  LARGE_INTEGER zero{}, end{};
  end.QuadPart = -1;
  if(edit){
    std::string token,next;
    expect(expected && bool(in>>token));
    if(action=="commit")expect(bool(in>>next) && key(next));
    if(action=="verify")expect(clean && info.PinState==CF_PIN_STATE_PINNED && info.OnDiskDataSize.QuadPart>=size);
    if(action=="snapshot")expect(!clean);
    versionCopy(file.h,action=="snapshot",token,next);
    if(action=="commit")id=next;
  } else if (action == "pin") {
    expect(clean);
    require(CfSetPinState(file.h, CF_PIN_STATE_PINNED, CF_SET_PIN_FLAG_NONE,
                          nullptr));
    require(
        CfHydratePlaceholder(file.h, zero, end, CF_HYDRATE_FLAG_NONE, nullptr));
    expect(inspect() && info.PinState == CF_PIN_STATE_PINNED &&
           info.OnDiskDataSize.QuadPart >= size);
  } else if (action == "unpin") {
    expect(clean);
    require(CfSetPinState(file.h, CF_PIN_STATE_UNPINNED, CF_SET_PIN_FLAG_NONE,
                          nullptr));
  } else if (action == "release") {
    expect(clean && info.OnDiskDataSize.QuadPart >= size &&
           (info.PinState == CF_PIN_STATE_UNPINNED || info.PinState == CF_PIN_STATE_UNSPECIFIED));
    require(CfDehydratePlaceholder(file.h, zero, end, CF_DEHYDRATE_FLAG_NONE,
                                   nullptr));
  } else
    expect(action == "add" || action == "state");
  clean = inspect();
  if (action != "state" && action != "verify")
    SHChangeNotify(action == "add" ? SHCNE_CREATE : SHCNE_UPDATEITEM,
                   SHCNF_PATHW | SHCNF_FLUSHNOWAIT, path.c_str(), nullptr);
  send("ok " + std::to_string(clean) + " " +
       std::to_string(info.PinState == CF_PIN_STATE_PINNED) + " " +
       std::to_string(info.OnDiskDataSize.QuadPart) + " " +
       std::to_string(info.FileId.QuadPart));
}
int main(int argc, char **argv) {
  if (argc != 4 || !key(argv[1]))
    return 2;
  owner = argv[1];
  previews = std::string(argv[3]) == "previews";
  _setmode(_fileno(stdin), _O_BINARY);
  CF_CONNECTION_KEY connection{};
  try {
    PWSTR local = nullptr;
    require(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &local));
    root = fs::path(local) / L"Floppy" / ("Cloud-" + owner.substr(0, 24));
    CoTaskMemFree(local);
    for (auto d = root.parent_path(); d != d.root_path(); d = d.parent_path())
      expect(!(GetFileAttributesW(d.c_str()) & FILE_ATTRIBUTE_REPARSE_POINT));
    wchar_t format[64]{};
    expect(GetVolumeInformationW(root.root_path().c_str(), nullptr, 0, nullptr,
                                 nullptr, nullptr, format, 64) &&
           !_wcsicmp(format, L"NTFS") &&
           GetDriveTypeW(root.root_path().c_str()) == DRIVE_FIXED);
    if (std::string(argv[2]) == "create") {
      expect(fs::create_directory(root));
      CF_SYNC_REGISTRATION reg{};
      reg.StructSize = sizeof(reg);
      reg.ProviderName = L"Floppy";
      reg.ProviderVersion = L"1.1";
      reg.ProviderId = {0x4431f662,
                        0xd257,
                        0x4b22,
                        {0x8f, 0xe8, 0xf1, 0x96, 0xd1, 0xc2, 0xbe, 0xa1}};
      reg.SyncRootIdentity = owner.data();
      reg.SyncRootIdentityLength = 64;
      CF_SYNC_POLICIES policies{};
      policies.StructSize = sizeof(policies);
      policies.Hydration.Primary = CF_HYDRATION_POLICY_PARTIAL;
      policies.Population.Primary = CF_POPULATION_POLICY_ALWAYS_FULL;
      policies.InSync = CF_INSYNC_POLICY_TRACK_FILE_ALL;
      require(CfRegisterSyncRoot(root.c_str(), &reg, &policies,
                                 CF_REGISTER_FLAG_NONE));
    }
    alignas(CF_SYNC_ROOT_STANDARD_INFO)
        BYTE b[sizeof(CF_SYNC_ROOT_STANDARD_INFO) + 64]{};
    require(CfGetSyncRootInfoByPath(root.c_str(), CF_SYNC_ROOT_INFO_STANDARD, b,
                                    sizeof(b), nullptr));
    auto &reg = *reinterpret_cast<CF_SYNC_ROOT_STANDARD_INFO *>(b);
    expect(reg.SyncRootIdentityLength == 64 &&
           !memcmp(reg.SyncRootIdentity, owner.data(), 64));
    Handle anchor;
    anchor.h = CreateFileW(
        root.c_str(), FILE_READ_ATTRIBUTES, FILE_SHARE_READ | FILE_SHARE_WRITE,
        nullptr, OPEN_EXISTING,
        FILE_FLAG_BACKUP_SEMANTICS | FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    BY_HANDLE_FILE_INFORMATION st{};
    expect(GetFileInformationByHandle(anchor.h, &st) &&
           ((static_cast<ULONGLONG>(st.nFileIndexHigh) << 32) |
            st.nFileIndexLow) ==
               static_cast<ULONGLONG>(reg.SyncRootFileId.QuadPart));
    rootID=reg.SyncRootFileId.QuadPart;
    const CF_CALLBACK_REGISTRATION callbacks[] = {
        {CF_CALLBACK_TYPE_FETCH_DATA, fetch},
        {CF_CALLBACK_TYPE_CANCEL_FETCH_DATA, cancel},
        {CF_CALLBACK_TYPE_NOTIFY_FILE_CLOSE_COMPLETION, closed},
        CF_CALLBACK_REGISTRATION_END};
    require(CfConnectSyncRoot(root.c_str(), callbacks, nullptr,
                              CF_CONNECT_FLAG_REQUIRE_PROCESS_INFO,
                              &connection));
    CfUpdateSyncProviderStatus(connection, CF_PROVIDER_STATUS_IDLE);
    send("ready " + std::to_string(reg.SyncRootFileId.QuadPart));
    std::thread worker;
    std::string line;
    while (std::getline(std::cin, line)) {
      if (line == "stop")
        break;
      if (line.rfind("data ", 0) == 0) {
        std::istringstream in(line);
        std::string verb, hex;
        unsigned long long n = 0;
        in >> verb >> n >> hex;
        std::lock_guard<std::mutex> lock(guard);
        auto entry = pending.find(n);
        if (entry != pending.end()) {
          try {
            entry->second->data = decode(hex);
          } catch (...) {
          }
          entry->second->done = true;
          changed.notify_all();
        }
      } else {
        if (worker.joinable())
          worker.join();
        worker = std::thread([line]() {
          try {
            command(line);
          } catch (const std::exception &e) {
            send(std::string("error ") + e.what());
          }
        });
      }
    }
    stopping = true;
    changed.notify_all();
    if (worker.joinable())
      worker.join();
    CfUpdateSyncProviderStatus(connection, CF_PROVIDER_STATUS_DISCONNECTED);
    require(CfDisconnectSyncRoot(connection));
  } catch (const std::exception &e) {
    send(std::string("error ") + e.what());
    return 1;
  }
  return 0;
}
