import Foundation

public struct AILocalTools {
    public let directory: URL
    public let city: String?
    private static let fileLimit = 4_096
    private static let entryLimit = 32
    private static let locale = Locale(identifier:"en_US_POSIX")

    public init(directory: URL, city: String?) {
        self.directory=directory; self.city=city
    }

    public func run(_ tool: AIControlTool, arguments: AIJSON?) throws -> String {
        var args: [String:AIJSON] = [:]
        if let arguments {
            guard case .object(let object)=arguments else { throw Failure.arguments }
            args=object
        }
        switch tool {
        case .currentTime:
            let zone=TimeZone.current
            let date=ISO8601DateFormatter()
            date.timeZone=zone
            return try json(["dateTime":date.string(from:Date()),"timeZone":zone.identifier])
        case .location:
            return try Self.cityObservation(city,source:city == nil ? "Not configured. Ask the user for their city." : "Set by the user")
        case .calculate:
            return try calculate(args)
        case .listFiles:
            let names=try files().map(\.lastPathComponent)
            return try json(["files":names])
        case .readFile:
            let file=try target(args)
            let values=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard values.isRegularFile==true,values.isSymbolicLink != true,let size=values.fileSize,size<=Self.fileLimit,
                  let content=String(data:try Data(contentsOf:file),encoding:.utf8) else { throw Failure.file }
            return try json(["name":file.lastPathComponent,"contents":content])
        case .writeFile:
            let file=try target(args)
            guard case .string(let content)=args["contents"],content.utf8.count <= Self.fileLimit else { throw Failure.size }
            let existing=try files()
            if existing.contains(where:{ $0.lastPathComponent==file.lastPathComponent }) {
                guard case .boolean(true)=args["overwrite"] else { throw Failure.exists }
            } else if existing.count>=Self.entryLimit { throw Failure.full }
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
            var root=directory
            var resources=URLResourceValues();resources.isExcludedFromBackup=true;try root.setResourceValues(resources)
            try Data(content.utf8).write(to:file,options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
            return try json(["written":file.lastPathComponent])
        default: throw Failure.arguments
        }
    }

    public static func cityObservation(_ city:String?,source:String) throws -> String {
        String(decoding:try JSONEncoder().encode(["city":city ?? "","source":source]),as:UTF8.self)
    }

    public enum Failure: String, Error {
        case arguments="Invalid arguments for this tool."
        case divideByZero="Cannot divide by zero."
        case arithmetic="The calculation exceeds supported decimal precision."
        case file="The file is not a readable UTF-8 workspace file."
        case size="A workspace file must be at most 4096 UTF-8 bytes."
        case exists="File already exists. Specify overwrite=true to replace it."
        case full="The workspace already contains 32 files."
    }

    private func files() throws -> [URL] {
        guard FileManager.default.fileExists(atPath:directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            .filter { file in
                let flags=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
                return Self.validName(file.lastPathComponent) && flags.isRegularFile==true && flags.isSymbolicLink != true
            }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func validName(_ name: String) -> Bool {
        name.range(of:#"\A[a-z0-9][a-z0-9_-]{0,59}\.(txt|md|json|csv)\z"#,options:.regularExpression) != nil
    }

    private func target(_ args: [String:AIJSON]) throws -> URL {
        guard case .string(let name)=args["name"],Self.validName(name) else { throw Failure.arguments }
        let file=directory.appendingPathComponent(name,isDirectory:false)
        if let flags=try? file.resourceValues(forKeys:[.isSymbolicLinkKey]),flags.isSymbolicLink==true { throw Failure.file }
        return file
    }

    private func number(_ arg: AIJSON?) throws -> Decimal {
        guard case .string(let value)=arg,
              value.range(of:#"\A[+-]?[0-9]+(\.[0-9]+)?\z"#,options:.regularExpression) != nil,
              value.filter(\.isNumber).count<=16,
              let decimal=Decimal(string:value,locale:Self.locale) else { throw Failure.arguments }
        return decimal
    }

    private func calculate(_ args: [String:AIJSON]) throws -> String {
        guard case .string(let operation)=args["operation"] else { throw Failure.arguments }
        var left=try number(args["left"]),right=try number(args["right"]),result=Decimal()
        let error: Decimal.CalculationError
        switch operation {
        case "add": error=NSDecimalAdd(&result,&left,&right,.plain)
        case "subtract": error=NSDecimalSubtract(&result,&left,&right,.plain)
        case "multiply": error=NSDecimalMultiply(&result,&left,&right,.plain)
        case "divide":
            guard right != 0 else { throw Failure.divideByZero }
            error=NSDecimalDivide(&result,&left,&right,.plain)
        default: throw Failure.arguments
        }
        guard error == .noError || (operation=="divide" && error == .lossOfPrecision) else { throw Failure.arithmetic }
        var rounded=false
        if operation=="divide" {
            var final=Decimal()
            NSDecimalRound(&final,&result,12,.plain)
            result=final
            var check=Decimal()
            rounded=NSDecimalMultiply(&check,&final,&right,.plain) != .noError || check != left
        }
        return try json(["value":NSDecimalString(&result,Self.locale),"rounded":rounded])
    }

    private func json(_ object: [String:Any]) throws -> String {
        String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]),as:UTF8.self)
    }
}
