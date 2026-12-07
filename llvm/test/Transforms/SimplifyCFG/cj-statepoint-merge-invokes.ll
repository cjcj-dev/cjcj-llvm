; RUN: opt -opaque-pointers -passes='simplifycfg<sink-common-insts>' -S < %s | FileCheck %s --check-prefixes=CJ,EXPERIMENTAL,ORDINARY,REF,PRIM,BUNDLE

%Ref = type { ptr addrspace(1), i64 }
%Prim = type { i64, i64 }

declare i32 @__gxx_personality_v0(...)
declare token @llvm.cj.gc.statepoint(...)
declare void @cleanup()
declare token @llvm.experimental.gc.statepoint.p0(i64, i32, ptr, i32, i32, ...)
declare fastcc void @raise_first() cold noreturn
declare fastcc void @raise_second() cold noreturn
declare void @may_throw(i32)
declare void @make_ref(ptr sret(%Ref))
declare void @make_prim(ptr sret(%Prim))
declare ptr @make_object()
declare ptr @objc_retainAutoreleasedReturnValue(ptr)
declare ptr @objc_unsafeClaimAutoreleasedReturnValue(ptr)

define void @cj_statepoints(i1 %cond) gc "cangjie" personality ptr @__gxx_personality_v0 {
; CJ-LABEL: define void @cj_statepoints(
; CJ: invoke fastcc token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @raise_first, i32 0, i32 0)
; CJ-NEXT: to label %{{.*}} unwind label %lpad
; CJ: invoke fastcc token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @raise_second, i32 0, i32 0)
; CJ-NEXT: to label %{{.*}} unwind label %lpad
entry:
  br i1 %cond, label %first, label %second
first:
  %sp1 = invoke fastcc token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @raise_first, i32 0, i32 0)
          to label %first.cont unwind label %lpad
second:
  %sp2 = invoke fastcc token (...) @llvm.cj.gc.statepoint(i64 0, i32 0, ptr @raise_second, i32 0, i32 0)
          to label %second.cont unwind label %lpad
first.cont:
  unreachable
second.cont:
  unreachable
lpad:
  %ex = landingpad { ptr, i32 } cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}

define void @experimental_statepoints(i1 %cond) gc "statepoint-example" personality ptr @__gxx_personality_v0 {
; EXPERIMENTAL-LABEL: define void @experimental_statepoints(
; EXPERIMENTAL: invoke fastcc token {{.*}} @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @raise_first,
; EXPERIMENTAL-NEXT: to label %{{.*}} unwind label %lpad
; EXPERIMENTAL: invoke fastcc token {{.*}} @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @raise_second,
; EXPERIMENTAL-NEXT: to label %{{.*}} unwind label %lpad
entry:
  br i1 %cond, label %first, label %second
first:
  %sp1 = invoke fastcc token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @raise_first, i32 0, i32 0, i32 0, i32 0)
          to label %first.cont unwind label %lpad
second:
  %sp2 = invoke fastcc token (i64, i32, ptr, i32, i32, ...) @llvm.experimental.gc.statepoint.p0(i64 0, i32 0, ptr elementtype(void ()) @raise_second, i32 0, i32 0, i32 0, i32 0)
          to label %second.cont unwind label %lpad
first.cont:
  unreachable
second.cont:
  unreachable
lpad:
  %ex = landingpad { ptr, i32 } cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}

define void @ordinary_invokes(i1 %cond) personality ptr @__gxx_personality_v0 {
; ORDINARY-LABEL: define void @ordinary_invokes(
; ORDINARY-NOT: invoke
; ORDINARY: invoke void @may_throw(i32 %{{.*}})
; ORDINARY-NEXT: to label %cont unwind label %lpad
; ORDINARY-NOT: invoke
; ORDINARY: {{^}}}
entry:
  br i1 %cond, label %first, label %second
first:
  invoke void @may_throw(i32 1) to label %cont unwind label %lpad
second:
  invoke void @may_throw(i32 2) to label %cont unwind label %lpad
cont:
  ret void
lpad:
  %ex = landingpad { ptr, i32 } cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}

define void @ref_sret_invokes(i1 %cond) gc "cangjie" personality ptr @__gxx_personality_v0 {
; REF-LABEL: define void @ref_sret_invokes(
; REF: invoke void @make_ref(ptr sret(%Ref) %a)
; REF-NEXT: to label %cont unwind label %lpad
; REF: invoke void @make_ref(ptr sret(%Ref) %b)
; REF-NEXT: to label %cont unwind label %lpad
entry:
  %a = alloca %Ref, align 8
  %b = alloca %Ref, align 8
  br i1 %cond, label %first, label %second
first:
  invoke void @make_ref(ptr sret(%Ref) %a) to label %cont unwind label %lpad
second:
  invoke void @make_ref(ptr sret(%Ref) %b) to label %cont unwind label %lpad
cont:
  ret void
lpad:
  %ex = landingpad { ptr, i32 } cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}

define void @ref_free_sret_invokes(i1 %cond) gc "cangjie" personality ptr @__gxx_personality_v0 {
; PRIM-LABEL: define void @ref_free_sret_invokes(
; PRIM-NOT: invoke
; PRIM: [[SLOT:%.*]] = select i1 %cond, ptr %a, ptr %b
; PRIM-NEXT: invoke void @make_prim(ptr sret(%Prim) [[SLOT]])
; PRIM-NEXT: to label %cont unwind label %lpad
; PRIM-NOT: invoke
; PRIM: {{^}}}
entry:
  %a = alloca %Prim, align 8
  %b = alloca %Prim, align 8
  br i1 %cond, label %first, label %second
first:
  invoke void @make_prim(ptr sret(%Prim) %a) to label %cont unwind label %lpad
second:
  invoke void @make_prim(ptr sret(%Prim) %b) to label %cont unwind label %lpad
cont:
  ret void
lpad:
  %ex = landingpad { ptr, i32 } cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}

; An attached-call bundle requires a function, so its operand cannot be a PHI.
define void @attached_call_invokes(i1 %cond) personality ptr @__gxx_personality_v0 {
; BUNDLE-LABEL: define void @attached_call_invokes(
; BUNDLE: invoke ptr @make_object() [ "clang.arc.attachedcall"(ptr @objc_retainAutoreleasedReturnValue) ]
; BUNDLE: invoke ptr @make_object() [ "clang.arc.attachedcall"(ptr @objc_unsafeClaimAutoreleasedReturnValue) ]
entry:
  br i1 %cond, label %first, label %second
first:
  %a = invoke ptr @make_object() [ "clang.arc.attachedcall"(ptr @objc_retainAutoreleasedReturnValue) ]
          to label %cont unwind label %lpad
second:
  %b = invoke ptr @make_object() [ "clang.arc.attachedcall"(ptr @objc_unsafeClaimAutoreleasedReturnValue) ]
          to label %cont unwind label %lpad
cont:
  ret void
lpad:
  %ex = landingpad { ptr, i32 } cleanup
  call void @cleanup()
  resume { ptr, i32 } %ex
}
