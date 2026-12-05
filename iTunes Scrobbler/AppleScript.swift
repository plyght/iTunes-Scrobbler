//
//  AppleScript.swift
//  iTunes Scrobbler
//
//  Created by Melchor Garau Madrigal on 08/10/2018.
//  Copyright © 2018 Melchor Garau Madrigal. All rights reserved.
//

import Foundation

struct AppleScriptError: Error {
    let message: String
    var number: Int? = nil
}

class AppleScript {

    private let script: NSAppleScript
    private let lineRegex = try! NSRegularExpression(pattern: "^(\\w[a-z0-9_\\-]+): +(.+)$", options: .caseInsensitive)
    private let numberRegex = try! NSRegularExpression(pattern: "^\\d+([.,]\\d+(E\\d+)?)?$", options: .caseInsensitive)

    init(_ code: String) {
        self.script = NSAppleScript(source: code)!
    }

    func runEvent() throws -> NSAppleEventDescriptor {
        var errors: NSDictionary?
        let result = script.executeAndReturnError(&errors)
        if let errors {
            let message = errors[NSAppleScript.errorMessage] as? String ?? "Unknown AppleScript error"
            let number = (errors[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            throw AppleScriptError(message: message, number: number)
        }
        return result
    }

    func run() throws -> [String: Any] {
        let res = try runEvent()

        return res.stringValue!
            .split(separator: "\n")
            .map { splitLine(String($0)) }
            .reduce(into: [:] as [String: Any]) { (res, line) in
                if line[2] == "null" {
                    res[line[1]] = nil
                } else if numberRegex.firstMatch(in: line[2], range: NSMakeRange(0, line[2].utf16.count)) != nil {
                    if line[2].contains(",") {
                        res[line[1]] = Double(line[2].replacingOccurrences(of: ",", with: "."))!
                    } else {
                        res[line[1]] = Double(line[2])!
                    }
                } else {
                    if line[2].first! == "\"" && line[2].last! == "\"" {
                        let start = line[2].index(line[2].startIndex, offsetBy: 1)
                        let end = line[2].index(line[2].endIndex, offsetBy: -1)
                        res[line[1]] = String(line[2][start..<end])
                    } else {
                        res[line[1]] = line[2]
                    }
                }
            }
    }

    private func splitLine(_ string: String) -> [String] {
        let matches = lineRegex.matches(in: string, range: NSMakeRange(0, string.utf16.count))
        let nsstr = (string as NSString)
        var res: [String] = []
        for i in 0..<matches[0].numberOfRanges {
            res.append(nsstr.substring(with: matches[0].range(at: i)))
        }
        return res
    }

}
