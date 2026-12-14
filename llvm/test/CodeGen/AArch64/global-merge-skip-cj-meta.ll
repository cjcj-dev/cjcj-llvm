; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -O2 < %s | FileCheck %s
; RUN: llc --cangjie-pipeline -mtriple=aarch64-unknown-linux-gnu -O2 -filetype=obj < %s -o /dev/null

; Regression test: AArch64 GlobalMerge must not merge Cangjie metadata globals
; (isCJMeta()) into @_MergedGlobals even when referenced by a minsize function.
; Folding CFileKlass TypeInfo globals into @_MergedGlobals strips their
; metadata section attributes and turns CFileReflect references into
; _MergedGlobals + offset, crashing AsmPrinter::transRef2OffsetForReflectGV.

%TypeInfo = type { ptr, i64 }
%ReflectMethod = type { ptr, ptr }

@"pkg:TypeA.ti" = internal global %TypeInfo { ptr null, i64 1 } #0
@"pkg:TypeB.ti" = internal global %TypeInfo { ptr null, i64 2 } #0
@"pkg:TypeA.ti.method0" = internal global %ReflectMethod { ptr @"pkg:TypeA.ti", ptr @"pkg:TypeB.ti" } #1
@plain_a = internal global i64 11
@plain_b = internal global i64 22

declare void @use_ptrs(ptr, ptr)

; CHECK-LABEL: cold_helper:
; CHECK-NOT: _MergedGlobals
; CHECK: adrp x0, "pkg:TypeA.ti"
; CHECK: adrp x1, "pkg:TypeB.ti"
define void @cold_helper() minsize optsize {
entry:
  call void @use_ptrs(ptr @"pkg:TypeA.ti", ptr @"pkg:TypeB.ti")
  ret void
}

; Verify ordinary non-metadata internal globals in minsize functions still
; remain eligible for GlobalMerge.
; CHECK-LABEL: merge_plain_globals:
; CHECK: adrp x0, .L_MergedGlobals
define void @merge_plain_globals() minsize optsize {
entry:
  call void @use_ptrs(ptr @plain_a, ptr @plain_b)
  ret void
}

; CHECK: .section .cjmetadata.typeinfo
; CHECK: "pkg:TypeA.ti":
; CHECK: "pkg:TypeB.ti":
; CHECK: .section .cjmetadata.reflect.gv
; CHECK: "pkg:TypeA.ti.method0":

attributes #0 = { "CFileKlass" }
attributes #1 = { "CFileReflect" }
