import CraCore
import Testing

struct ViaROSInterfaceTests {
    @Test func messageTypesAndDefaults() throws {
        let text = """
        # Parent frame
        std_msgs/Header header
        string<=16[<=4] names ["arm#1", "arm#2"] # labels
        uint8 STATE_IDLE=0
        float32[3] origin [1, -2, 3]
        """
        let sections = try #require(ViaROSInterface.sections("MSG", text))
        #expect(sections.count == 1)
        let fields = sections[0]
        #expect(fields.map(\.type) == ["std_msgs/Header", "string<=16[<=4]", "uint8", "float32[3]"])
        #expect(fields.map(\.name) == ["header", "names", "STATE_IDLE", "origin"])
        #expect(fields.map(\.value) == ["", #"["arm#1", "arm#2"]"#, "=0", "[1, -2, 3]"])
        #expect(fields.map(\.comment) == ["Parent frame", "labels", "", ""])
    }

    @Test func emptySectionsAreSignificant() throws {
        let service = try #require(ViaROSInterface.sections("srv", "--- # Reset\r\nbool ok"))
        #expect(service.map(\.count) == [0, 1])
        let action = try #require(ViaROSInterface.sections("action", "float64 goal\n---\n---\nfloat64 progress"))
        #expect(action.map(\.count) == [1, 0, 1])
    }

    @Test func unsupportedOrExcessiveInputFallsBackToSource() {
        for (ext, source) in [("txt","bool ok"), ("srv","bool ok"), ("msg","bool x\n---\nbool y"),
                              ("msg","unrecognized"), ("msg","bool ok\nbad line!"),
                              ("msg",String(repeating:"float64 value\n",count:1025)),
                              ("msg","string data " + String(repeating:"x",count:65536))] {
            #expect(ViaROSInterface.sections(ext,source) == nil)
        }
    }
}
