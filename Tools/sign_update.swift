#!/usr/bin/env swift
import CryptoKit
import Foundation

// 更新清单签名工具（Ed25519）。
//
// 用法：
//   生成密钥对（只做一次，私钥不入库）：swift Tools/sign_update.swift generate <key-file>
//   签名清单：                          swift Tools/sign_update.swift sign <key-file> <input-file> [output-file]
//
// 私钥文件内容是 Ed25519 32 字节种子的 base64，权限 0600；签名输出是 64 字节签名的 base64。
// 客户端内嵌对应公钥，拿到 SHA256SUMS 与 SHA256SUMS.sig 后先验签再谈校验和——
// 即使 Release 资产被替换，没有私钥也伪造不出能通过验签的清单。

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("sign_update: \(message)\n".utf8))
    exit(1)
}

func readKey(_ path: String) -> Curve25519.Signing.PrivateKey {
    guard let raw = try? String(contentsOfFile: path, encoding: .utf8)
        .trimmingCharacters(in: .whitespacesAndNewlines),
        let seed = Data(base64Encoded: raw),
        seed.count == 32,
        let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else {
        fail("私钥文件无效：\(path)（应为 Ed25519 32 字节种子的 base64）")
    }
    return key
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "generate":
    guard args.count == 2 else { fail("用法：sign_update generate <key-file>") }
    let path = args[1]
    guard !FileManager.default.fileExists(atPath: path) else {
        fail("私钥文件已存在，拒绝覆盖：\(path)")
    }
    let key = Curve25519.Signing.PrivateKey()
    let directory = URL(fileURLWithPath: path).deletingLastPathComponent()
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let payload = key.rawRepresentation.base64EncodedString() + "\n"
    guard FileManager.default.createFile(
        atPath: path, contents: Data(payload.utf8),
        attributes: [.posixPermissions: 0o600]
    ) else { fail("无法写入私钥文件：\(path)") }
    print("private-key: \(path)")
    print("public-key: \(key.publicKey.rawRepresentation.base64EncodedString())")

case "sign":
    guard args.count == 3 || args.count == 4 else {
        fail("用法：sign_update sign <key-file> <input-file> [output-file]")
    }
    let key = readKey(args[1])
    guard let data = FileManager.default.contents(atPath: args[2]) else {
        fail("读不到待签名文件：\(args[2])")
    }
    let signature: Data
    do {
        signature = try key.signature(for: data)
    } catch {
        fail("签名失败：\(error.localizedDescription)")
    }
    let out = signature.base64EncodedString() + "\n"
    if args.count == 4 {
        guard (try? out.write(toFile: args[3], atomically: true, encoding: .utf8)) != nil else {
            fail("写不出签名文件：\(args[3])")
        }
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: args[3])
    } else {
        print(signature.base64EncodedString())
    }

default:
    fail("未知子命令；支持 generate / sign")
}
