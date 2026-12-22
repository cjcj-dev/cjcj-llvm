add_lldb_library(lldbPluginPlatformOHOS PLUGIN
  PlatformOHOS.cpp
  HdcClient.cpp
  PlatformOHOSRemoteGDBServer.cpp

  LINK_LIBS
    lldbCore
    lldbHost
    lldbPluginPlatformLinux
    lldbPluginPlatformGDB
  LINK_COMPONENTS
    Support
  )
