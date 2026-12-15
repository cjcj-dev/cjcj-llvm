; RUN: opt --cangjie-pipeline -passes='cj-string-literal-opt,verify' -S %s | FileCheck %s
; RUN: opt --cangjie-pipeline -passes='default<O2>' -debug-pass-manager -disable-output %s 2>&1 | FileCheck %s --check-prefix=PIPELINE
; RUN: opt --cangjie-pipeline -passes='default<O2>' -S %s | FileCheck %s --check-prefix=O2

; PIPELINE: Running pass: CJStringLiteralOptPass on _CN7default6callerHv

%"record.std.core:String" = type { ptr addrspace(1), i32, i32 }

@.cjstring.backing = private global ptr addrspace(1) null
@"$const_cjstring.empty" = private constant %"record.std.core:String" zeroinitializer

declare ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr)
declare void @llvm.cj.memset.p0(ptr, i8, i64, i1)
declare void @_CN7default7consumeHRNat6StringE(ptr) gc "cangjie"
declare void @_CN7default10consumeLenHi(i32) gc "cangjie"

; CHECK-LABEL: define void @_CN7default6callerHv()
; CHECK:       %string.literal.1 = alloca %"record.std.core:String"
; CHECK-NOT:   alloca %"record.std.core:String"
; CHECK:       call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
; CHECK-NOT:   @llvm.cj.gcread.static.ref
; CHECK:       call void @_CN7default7consumeHRNat6StringE(ptr %string.literal.1)
; CHECK:       br label %next
; CHECK:       next:
; CHECK-NOT:   @llvm.cj.gcread.static.ref
; CHECK:       call void @_CN7default7consumeHRNat6StringE(ptr %string.literal.1)
; CHECK:       ret void
; O2-LABEL:    define void @_CN7default6callerHv()
; O2:          call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr nonnull @.cjstring.backing)
; O2-NOT:      @llvm.cj.gcread.static.ref
; O2-LABEL:    define void @_CN7default6branchHb(i1 %cond)
define void @_CN7default6callerHv() gc "cangjie" {
entry:
  %string.literal.1 = alloca %"record.std.core:String", align 8
  %string.literal.2 = alloca %"record.std.core:String", align 8
  call void @llvm.cj.memset.p0(ptr align 8 %string.literal.1, i8 0, i64 16, i1 false)
  call void @llvm.cj.memset.p0(ptr align 8 %string.literal.2, i8 0, i64 16, i1 false)
  %b1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
  %s1.f0 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 0
  store ptr addrspace(1) %b1, ptr %s1.f0, align 8
  %off1.ptr = getelementptr inbounds %"record.std.core:String", ptr @"$const_cjstring.empty", i32 0, i32 1
  %off1 = load i32, ptr %off1.ptr, align 4
  %s1.f1 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 1
  store i32 %off1, ptr %s1.f1, align 4
  %s1.f2 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 2
  store i32 0, ptr %s1.f2, align 4
  call void @_CN7default7consumeHRNat6StringE(ptr %string.literal.1)
  br label %next

next:
  %b2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
  %s2.f0 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 0
  store ptr addrspace(1) %b2, ptr %s2.f0, align 8
  %off2.ptr = getelementptr inbounds %"record.std.core:String", ptr @"$const_cjstring.empty", i32 0, i32 1
  %off2 = load i32, ptr %off2.ptr, align 4
  %s2.f1 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 1
  store i32 %off2, ptr %s2.f1, align 4
  %s2.f2 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 2
  store i32 0, ptr %s2.f2, align 4
  call void @_CN7default7consumeHRNat6StringE(ptr %string.literal.2)
  ret void
}

; Non-dominating sibling branches must keep both backing reads and both allocas.
; CHECK-LABEL: define void @_CN7default6branchHb(i1 %cond)
; CHECK:       %string.literal.1 = alloca %"record.std.core:String"
; CHECK:       %string.literal.2 = alloca %"record.std.core:String"
; CHECK:       then:
; CHECK:       @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
; CHECK:       else:
; CHECK:       @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
define void @_CN7default6branchHb(i1 %cond) gc "cangjie" {
entry:
  %string.literal.1 = alloca %"record.std.core:String", align 8
  %string.literal.2 = alloca %"record.std.core:String", align 8
  call void @llvm.cj.memset.p0(ptr align 8 %string.literal.1, i8 0, i64 16, i1 false)
  call void @llvm.cj.memset.p0(ptr align 8 %string.literal.2, i8 0, i64 16, i1 false)
  br i1 %cond, label %then, label %else

then:
  %b1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
  %s1.f0 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 0
  store ptr addrspace(1) %b1, ptr %s1.f0, align 8
  %off1.ptr = getelementptr inbounds %"record.std.core:String", ptr @"$const_cjstring.empty", i32 0, i32 1
  %off1 = load i32, ptr %off1.ptr, align 4
  %s1.f1 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 1
  store i32 %off1, ptr %s1.f1, align 4
  %s1.f2 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 2
  store i32 0, ptr %s1.f2, align 4
  call void @_CN7default7consumeHRNat6StringE(ptr %string.literal.1)
  ret void

else:
  %b2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
  %s2.f0 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 0
  store ptr addrspace(1) %b2, ptr %s2.f0, align 8
  %off2.ptr = getelementptr inbounds %"record.std.core:String", ptr @"$const_cjstring.empty", i32 0, i32 1
  %off2 = load i32, ptr %off2.ptr, align 4
  %s2.f1 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 1
  store i32 %off2, ptr %s2.f1, align 4
  %s2.f2 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 2
  store i32 0, ptr %s2.f2, align 4
  call void @_CN7default7consumeHRNat6StringE(ptr %string.literal.2)
  ret void
}

; Dominating alloca hoisted before earlier entry-block GEP and max alignment kept.
; CHECK-LABEL: define void @_CN7default10hoistAlignHv()
; CHECK:       %string.literal.1 = alloca %"record.std.core:String", align 16
; CHECK-NEXT:  %s2.len.ptr = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 2
; CHECK-NOT:   alloca %"record.std.core:String"
; CHECK:       call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
; CHECK-NOT:   @llvm.cj.gcread.static.ref
define void @_CN7default10hoistAlignHv() gc "cangjie" {
entry:
  %string.literal.2 = alloca %"record.std.core:String", align 16
  %s2.len.ptr = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 2
  %string.literal.1 = alloca %"record.std.core:String", align 8
  call void @llvm.cj.memset.p0(ptr align 16 %string.literal.2, i8 0, i64 16, i1 false)
  call void @llvm.cj.memset.p0(ptr align 8 %string.literal.1, i8 0, i64 16, i1 false)
  %b1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
  %s1.f0 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 0
  store ptr addrspace(1) %b1, ptr %s1.f0, align 8
  %off1.ptr = getelementptr inbounds %"record.std.core:String", ptr @"$const_cjstring.empty", i32 0, i32 1
  %off1 = load i32, ptr %off1.ptr, align 4
  %s1.f1 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 1
  store i32 %off1, ptr %s1.f1, align 4
  %s1.f2 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.1, i32 0, i32 2
  store i32 0, ptr %s1.f2, align 4
  call void @_CN7default7consumeHRNat6StringE(ptr %string.literal.1)
  br label %next

next:
  %b2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
  %s2.f0 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 0
  store ptr addrspace(1) %b2, ptr %s2.f0, align 8
  %off2.ptr = getelementptr inbounds %"record.std.core:String", ptr @"$const_cjstring.empty", i32 0, i32 1
  %off2 = load i32, ptr %off2.ptr, align 4
  %s2.f1 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 1
  store i32 %off2, ptr %s2.f1, align 4
  %s2.f2 = getelementptr inbounds %"record.std.core:String", ptr %string.literal.2, i32 0, i32 2
  store i32 0, ptr %s2.f2, align 4
  %len = load i32, ptr %s2.len.ptr, align 4
  call void @_CN7default10consumeLenHi(i32 %len)
  ret void
}

; Package initializers (_CGP*) and string materializers must be skipped.
; CHECK-LABEL: define void @_CGP7default2iiHv()
; CHECK:       @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
; CHECK:       @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
define void @_CGP7default2iiHv() gc "cangjie" {
entry:
  %b1 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
  %b2 = call ptr addrspace(1) @llvm.cj.gcread.static.ref(ptr @.cjstring.backing)
  ret void
}
