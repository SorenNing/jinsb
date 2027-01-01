// BaimoSigner.swift - ObjC bridge over ZsignSwift (khcrysalis/Zsign-Package, branch "package").
// API as used by Feather's ZsignHandler/TweakHandler:
//   Zsign.sign(appPath:provisionPath:p12Path:p12Password:entitlementsPath:removeProvision:completion:)
//   Zsign.injectDyLib(appExecutable:with:)
//   Zsign.changeDylibPath(...) for CydiaSubstrate rewrite
import Foundation
import Zsign

@objc final class BaimoSigner: NSObject {
    /// Sign an extracted .app in place. completion(success, errorMessage)
    @objc static func signApp(atPath appPath: String,
                              provisionPath: String,
                              p12Path: String,
                              p12Password: String,
                              completion: @escaping (Bool, String?) -> Void) {
        var finished = false
        let done: (Bool, String?) -> Void = { ok, msg in
            if finished { return }
            finished = true
            completion(ok, msg)
        }
        let started = Zsign.sign(
            appPath: appPath,
            provisionPath: provisionPath,
            p12Path: p12Path,
            p12Password: p12Password,
            entitlementsPath: "",
            removeProvision: false,
            completion: { success in
                done(success, success ? nil : "签名失败（证书、密码或描述文件可能不对）")
            }
        )
        if !started {
            done(false, "签名启动失败（证书或描述文件可能不对）")
        }
    }

    /// Copy dylib into <app>/Frameworks and add LC_LOAD_DYLIB to main executable.
    @objc static func injectDylib(_ dylibPath: String, intoAppAtPath appPath: String) -> String? {
        let fm = FileManager.default
        let appURL = URL(fileURLWithPath: appPath)
        guard let bundle = Bundle(url: appURL),
              let execName = bundle.executableURL?.lastPathComponent else {
            return "找不到应用主程序"
        }
        let frameworks = appURL.appendingPathComponent("Frameworks")
        try? fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let dest = frameworks.appendingPathComponent((dylibPath as NSString).lastPathComponent)
        try? fm.removeItem(at: dest)
        do { try fm.copyItem(atPath: dylibPath, toPath: dest.path) }
        catch { return "复制 dylib 失败：\(error.localizedDescription)" }
        // Rewrite hardcoded CydiaSubstrate path like Feather does (best effort).
        _ = Zsign.changeDylibPath(
            appExecutable: dest.path,
            for: "/Library/Frameworks/CydiaSubstrate.framework/CydiaSubstrate",
            with: "@rpath/CydiaSubstrate.framework/CydiaSubstrate"
        )
        let execPath = appURL.appendingPathComponent(execName).path
        let loadPath = "@executable_path/Frameworks/\(dest.lastPathComponent)"
        if !Zsign.injectDyLib(appExecutable: execPath, with: loadPath) {
            return "注入 dylib 失败（主程序可能没有空位加加载命令）"
        }
        return nil
    }
}
