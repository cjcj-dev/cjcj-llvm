; REQUIRES: x86-registered-target, aarch64-registered-target
; Verify native linker-boundary section naming and RO/RW split across ELF,
; Mach-O, and COFF, including -data-sections preserving C-identifier names via
; ELF unique section IDs.
;
; RUN: llc --cangjie-pipeline -mtriple=x86_64-unknown-linux-gnu -data-sections < %s | FileCheck %s --check-prefix=ELF
; RUN: llc --cangjie-pipeline -mtriple=x86_64-apple-macosx15.0 < %s | FileCheck %s --check-prefix=MACHO
; RUN: llc --cangjie-pipeline -mtriple=x86_64-pc-windows-gnu < %s | FileCheck %s --check-prefix=COFF

target datalayout = "e-m:e-p:64:64-p1:64:64-i64:64-n8:16:32:64-S128"

%TI = type { ptr, i64 }
%GCTib = type { i32, [1 x i8] }

@sample_ti = internal global %TI { ptr null, i64 1 } #0
@sample_tt = internal global %TI { ptr null, i64 2 } #1
@sample_gctib = internal global %GCTib { i32 1, [1 x i8] c"\01" } #2
@sample_mtable = internal global %TI { ptr null, i64 3 } #3
@sample_root = global i8 addrspace(1)* null #4
@cj.sdk.version = internal constant [6 x i8] c"0.0.2\00"

define void @sample_fn() gc "cangjie" {
entry:
  ret void
}

attributes #0 = { "CFileKlass" }
attributes #1 = { "cj_tt" }
attributes #2 = { "CFileGCTib" }
attributes #3 = { "CFileMTable" }
attributes #4 = { "CJGlobalValue" }

!llvm.module.flags = !{!0}
!0 = !{i32 2, !"Cangjie_PACKAGE_ID", !"native_sec_test"}

; Verify ELF output (C-identifier names, RO tables without "w", root tables with "R", and
; -data-sections using unique IDs instead of ".sym" suffixes.
; ELF-NOT: .cjmetadata.
; ELF-NOT: cjmeta_typeinfo.
; ELF-NOT: cjmeta_typetemplate.
; ELF-DAG: .section cjmeta_sdk_version,"awR",@progbits
; ELF-DAG: .section cjmeta_stackmap,"a",@progbits
; ELF-DAG: .section cjmeta_methodinfo,"a",@progbits
; ELF-DAG: .section cjmeta_stringpooldict,"a",@progbits
; ELF-DAG: .section cjmeta_stringpool,"a",@progbits
; ELF-DAG: .section cjmeta_gctib,"a",@progbits,unique,
; ELF-DAG: .section cjmeta_gcroots,"awR",@progbits
; ELF-DAG: .section cjmeta_typetemplate,"aw",@progbits,unique,
; ELF-DAG: .section cjmeta_typeinfo,"awR",@progbits,unique,
; ELF-DAG: .section cjmeta_mtable,"aw",@progbits,unique,
; ELF-DAG: .section cjmeta_gcflags,"aR",@progbits

; Verify Mach-O output (read-only/relro tables in __DATA_CONST, mutable tables in __CJ_METADATA).
; MACHO-DAG: .section __DATA_CONST,__cjsdkversion,regular,no_dead_strip
; MACHO-DAG: .section __DATA_CONST,__cjstackmap,regular,no_dead_strip
; MACHO-DAG: .section __DATA_CONST,__cjmethodinfo,regular,no_dead_strip
; MACHO-DAG: .section __DATA_CONST,__cjgctib
; MACHO-DAG: .section __DATA_CONST,__cjgcroots,regular,no_dead_strip
; MACHO-DAG: .section __DATA_CONST,__cjgcflags,regular,no_dead_strip
; MACHO-DAG: .section __CJ_METADATA,__cjtemplate
; MACHO-DAG: .section __CJ_METADATA,__cjtypeinfo
; MACHO-DAG: .section __CJ_METADATA,__cjmtable

; Verify COFF output (grouped section "$m" subsections, RO tables with "dr", RW with "dw").
; COFF-DAG: .section .cjsdkv$m,"dw"
; COFF-DAG: .section .cjsm$m,"dr"
; COFF-DAG: .section .cjmthd$m,"dr"
; COFF-DAG: .section .cjgctib$m,"dr"
; COFF-DAG: .section .cjgcrts$m,"dw"
; COFF-DAG: .section .cjtt$m,"dw"
; COFF-DAG: .section .cjti$m,"dw"
; COFF-DAG: .section .cjmtbl$m,"dw"
; COFF-DAG: .section .cjgcflg$m,"dr"
