// Run from the repository root on macOS, before opening Xcode.
// This project uses explicit PBX groups (objectVersion 56), not synchronized folders.
import Foundation

let url = URL(fileURLWithPath:"FRB.xcodeproj/project.pbxproj")
var source = try String(contentsOf:url, encoding:.utf8).replacingOccurrences(of:"\r\n",with:"\n")
let sources = ["CloudAccount","CloudAccess","CloudSchool","SchoolStore","Portal"]
let products = ["FirebaseAuth","FirebaseMessaging","FirebaseAppCheck","FirebaseCore","FirebaseFirestore"]
func insert(_ value:String, into anchor:String) {
    guard let range = source.range(of:anchor) else { fatalError("Missing PBX anchor " + anchor) }
    source.insert(contentsOf:value, at:range.upperBound)
}
func object(_ id:String,_ value:String) {
    insert("\n    " + id + " = { " + value + " };",into:"\"objects\" = {")
}
func identifier(_ number:Int) -> String { String(format:"FB01%020d",number) }
let package = identifier(1)
if !source.contains(package) {
    object(package,"isa = XCRemoteSwiftPackageReference; repositoryURL = \"https://github.com/firebase/firebase-ios-sdk.git\"; requirement = { kind = upToNextMajorVersion; minimumVersion = 12.10.0; };")
    insert("\n      packageReferences = ("+package+");",into:"\"isa\" = \"PBXProject\";")
    for (i,name) in products.enumerated() {
        let product = identifier(10+i), build = identifier(20+i)
        object(product,"isa = XCSwiftPackageProductDependency; package = \(package); productName = \(name);")
        object(build,"isa = PBXBuildFile; productRef = \(product);")
        insert(build+", ",into:"\"E341784397A5D6E6D07872EC\" = {\n      \"isa\" = \"PBXFrameworksBuildPhase\";\n      \"buildActionMask\" = 2147483647;\n      \"files\" = (")
    }
    let ids = products.indices.map{identifier(10+$0)}.joined(separator:", ")
    insert("\n      packageProductDependencies = ("+ids+");",into:"\"productName\" = \"FRB\";")
    for (i,name) in sources.enumerated() {
        let file = identifier(30+i), build = identifier(40+i)
        object(file,"isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = \"FRB/\(name).swift\"; sourceTree = \"<group>\";")
        object(build,"isa = PBXBuildFile; fileRef = \(file);")
        insert(file+", ",into:"\"0D6E4079E36703EBD37C0072\" = {\n      \"isa\" = \"PBXGroup\";\n      \"children\" = (")
        insert(build+", ",into:"\"56EE784832937C669D0356F8\" = {\n      \"isa\" = \"PBXSourcesBuildPhase\";\n      \"buildActionMask\" = 2147483647;\n      \"files\" = (")
    }
    _ = try PropertyListSerialization.propertyList(from:Data(source.utf8),format:nil)
    try source.write(to:url,atomically:true,encoding:.utf8)
}
for name in sources { precondition(source.contains("FRB/\(name).swift")) }
for product in products { precondition(source.contains("productName = \(product);")) }
print("Firebase packages and app sources verified")
