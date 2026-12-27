import Foundation
let report = SafeDiagnostics.report(version:"0.8.16", os:"15.2.1", previousCrash:true, exception:true,
                                    notesError:true, mediaError:false)
precondition(report.contains("0.8.16") && report.contains("NORA-01") && report.contains("NORA-03"))
let sample = SafeDiagnostics.report(version:"token:unsafe",os:"/Users/name",previousCrash:false,exception:false,notesError:false,mediaError:false)
precondition(!sample.contains("unsafe") && !sample.contains("Users") && !sample.contains("NORA-"))
print("PASS: explicit diagnostic fields, only version numbers and error codes")
