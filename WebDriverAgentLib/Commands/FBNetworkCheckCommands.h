#import <Foundation/Foundation.h>
#import "FBCommandHandler.h"

/**
 Network test endpoints:
   POST /wda/networkCheck     {"url": "...", "timeout": 10}   one-off request, reports IP family
   POST /wda/downloadStart    {"url": "...", "maxSeconds": 0} start a looping background download
   POST /wda/downloadStop                                     stop it, returns final totals
   GET  /wda/downloadStatus                                   live snapshot
 */
@interface FBNetworkCheckCommands : NSObject <FBCommandHandler>
@end
