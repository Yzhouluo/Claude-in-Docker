// Submit completed IME text through the application input context. No X key
// remapping, system clipboard access, keystroke recording or child commands.
#include <fcitx/addonfactory.h>
#include <fcitx/addoninstance.h>
#include <fcitx/addonmanager.h>
#include <fcitx/inputcontext.h>
#include <fcitx/instance.h>
#include <fcitx-utils/event.h>
#include <fcitx-utils/utf8.h>
#include <sys/stat.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <cstring>
#include <memory>
#include <string>

namespace {
constexpr char path[] = "/tmp/cid-runtime/cid-ime.sock";
class Commit final : public fcitx::AddonInstance {
    fcitx::Instance *instance_;
    int fd_ = -1;
    std::unique_ptr<fcitx::EventSourceIO> source_;

    std::string process(const std::string &msg) {
        auto *ic = instance_->lastFocusedInputContext();
        if (!ic || !ic->hasFocus()) return "-";
        // Disable this shortcut for PIN/password fields. The normal keyboard
        // and the in-session input method remain available.
        const auto flags = ic->capabilityFlags();
        if (flags.test(fcitx::CapabilityFlag::Password) ||
            flags.test(fcitx::CapabilityFlag::Disable)) return "-";
        std::string token;
        const char digits[] = "0123456789abcdef";
        for (auto b : ic->uuid()) {
            token += digits[b >> 4]; token += digits[b & 15];
        }
        if (msg == "?") return token;
        if (msg.size() < 34 || msg.compare(0,32,token) != 0 || msg[32] != '\n') return "-";
        auto text = msg.substr(33);
        if (text.size() > 8192 || !fcitx::utf8::validate(text)) return "-";
        for (unsigned char c : text) if (c < 32 || c == 127) return "-";
        ic->commitString(text);
        return "+";
    }
    void receive() {
        sockaddr_un from{};
        socklen_t len = sizeof(from);
        char buf[8256];
        const auto n = recvfrom(fd_,buf,sizeof(buf),MSG_TRUNC,
                                reinterpret_cast<sockaddr*>(&from),&len);
        if (n <= 0 || n > static_cast<ssize_t>(sizeof(buf)) ||
            len > sizeof(from) || len < offsetof(sockaddr_un, sun_path)+2) return;
        // Only reply to the gate's ephemeral socket in the private runtime directory.
        constexpr char prefix[] = "/tmp/cid-runtime/reply-";
        if (std::strncmp(from.sun_path, prefix, sizeof(prefix)-1)) return;
        auto out = process(std::string(buf,n));
        (void)sendto(fd_,out.data(),out.size(),MSG_NOSIGNAL,
                     reinterpret_cast<sockaddr*>(&from),len);
    }
public:
    explicit Commit(fcitx::Instance *i) : instance_(i) {
        fd_ = socket(AF_UNIX, SOCK_DGRAM|SOCK_NONBLOCK|SOCK_CLOEXEC, 0);
        if (fd_ < 0) return;
        sockaddr_un addr{};
        addr.sun_family = AF_UNIX;
        std::memcpy(addr.sun_path,path,sizeof(path));
        unlink(path);
        if (bind(fd_,reinterpret_cast<sockaddr*>(&addr),sizeof(addr)) ||
            chmod(path,0600)) { close(fd_); fd_ = -1; return; }
        source_ = i->eventLoop().addIOEvent(fd_,fcitx::IOEventFlag::In,
            [this](fcitx::EventSourceIO*,int,fcitx::IOEventFlags) {
                receive(); return true;
            });
    }
    ~Commit() override {
        source_.reset();
        if (fd_ >= 0) { close(fd_); unlink(path); }
    }
};
class Factory final : public fcitx::AddonFactory {
public:
    fcitx::AddonInstance *create(fcitx::AddonManager *m) override {
        return new Commit(m->instance());
    }
};
}
FCITX_ADDON_FACTORY_V2_BACKWARDS(cidcommit, Factory)
