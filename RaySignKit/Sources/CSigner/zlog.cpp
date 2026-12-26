// Replaces Zsign's console logger. Errors are kept for rs_last_error; everything else is dropped so
// certificate names and paths never reach the device log.
#include "zlog_capture.h"
#include "common.h"

int ZLog::g_nLogLevel = ZLog::E_ERROR;

std::string &rs_error_text()
{
    static thread_local std::string text;
    return text;
}

static void Capture(const char *message)
{
    std::string &text = rs_error_text();
    std::string line = message ? message : "";
    if (line.compare(0, 4, ">>> ") == 0) line.erase(0, 4);
    while (!line.empty() && (line.back() == '\n' || line.back() == ' ')) line.pop_back();
    if (line.empty()) return;
    if (!text.empty()) text += " ";
    text += line;
}

void ZLog::_Print(const char *, int) {}
void ZLog::Print(int, const char *) {}
void ZLog::PrintV(int, const char *, ...) {}
void ZLog::Print(const char *) {}
void ZLog::PrintV(const char *, ...) {}
void ZLog::Debug(const char *) {}
void ZLog::DebugV(const char *, ...) {}
bool ZLog::Warn(const char *) { return false; }
bool ZLog::WarnV(const char *, ...) { return false; }
bool ZLog::Success(const char *) { return true; }
bool ZLog::SuccessV(const char *, ...) { return true; }
bool ZLog::Error(const char *message) { Capture(message); return false; }
bool ZLog::ErrorV(const char *format, ...)
{
    FORMAT_V(format, line);
    Capture(line);
    return false;
}
bool ZLog::PrintResult(bool success, const char *message) { return success ? true : Error(message); }
bool ZLog::PrintResultV(bool success, const char *format, ...)
{
    FORMAT_V(format, line);
    return success ? true : Error(line);
}
