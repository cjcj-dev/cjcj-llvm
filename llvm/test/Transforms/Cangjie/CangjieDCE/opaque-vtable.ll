; RUN: opt --opaque-pointers -passes=globaldce --cangjie-pipeline -verify-each -S %s | FileCheck %s

%ExtensionDef = type { i32, i8, i8, i16, ptr, ptr, ptr, ptr }
@Impl = external global i8
@Iface = internal global i8 1
@table = internal global [1 x ptr] [ptr @unused]
@ext = global %ExtensionDef { i32 0, i8 1, i8 0, i16 0, ptr @Impl, ptr @Iface, ptr null, ptr @table }, !inheritedType !0 #0
attributes #0 = { "CFileMTable" }
!0 = !{!"Iface"}

; With no virtual call site, the extension survives but its method is dead.
; CHECK: @table = internal global [1 x ptr] zeroinitializer
; CHECK: @ext = global %ExtensionDef
; CHECK-NOT: define internal void @unused(
define internal void @unused() {
  ret void
}
