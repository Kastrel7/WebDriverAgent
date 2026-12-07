#import "FBNetworkCheckCommands.h"
#import "FBRoute.h"
#import "FBRouteRequest.h"
#import "FBResponsePayload.h"

#pragma mark - One-off request (reports which IP family was used)

@interface FBNetworkCheckDelegate : NSObject <NSURLSessionTaskDelegate>
@property (nonatomic, copy) NSString *remoteAddress;
@property (nonatomic, copy) NSString *localAddress;
@property (nonatomic, assign) NSTimeInterval duration;
@end

@implementation FBNetworkCheckDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)metrics {
  NSURLSessionTaskTransactionMetrics *m = metrics.transactionMetrics.lastObject;
  self.remoteAddress = m.remoteAddress;
  self.localAddress = m.localAddress;
  self.duration = metrics.taskInterval.duration;
}
@end

#pragma mark - Looping background download

@interface FBDownloadManager : NSObject <NSURLSessionDataDelegate>
+ (instancetype)shared;
- (BOOL)startWithURL:(NSURL *)url maxSeconds:(double)maxSeconds;
- (NSDictionary *)stop;
- (NSDictionary *)status;
@end

@implementation FBDownloadManager {
  NSURLSession *_session;
  NSURLSessionDataTask *_task;
  NSURL *_url;
  BOOL _running;
  NSInteger _runId;
  long long _bytes;
  CFAbsoluteTime _start, _end, _markTime;
  long long _markBytes;
  NSString *_remote;
  NSString *_lastError;
  NSInteger _restarts, _status;
}

+ (instancetype)shared {
  static FBDownloadManager *manager;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ manager = [FBDownloadManager new]; });
  return manager;
}

- (BOOL)startWithURL:(NSURL *)url maxSeconds:(double)maxSeconds {
  @synchronized (self) {
    if (_running) return NO;
    _url = url;
    _bytes = 0;
    _restarts = 0;
    _status = 0;
    _remote = nil;
    _lastError = nil;
    _start = CFAbsoluteTimeGetCurrent();
    _end = 0;
    _markTime = _start;
    _markBytes = 0;
    _running = YES;
    NSInteger run = ++_runId;

    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.timeoutIntervalForRequest = 30;
    _session = [NSURLSession sessionWithConfiguration:config
                                             delegate:self
                                        delegateQueue:[NSOperationQueue new]];
    [self beginTask];

    if (maxSeconds > 0) {   // safety net so a forgotten download cannot run forever
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(maxSeconds * NSEC_PER_SEC)),
                     dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @synchronized (self) {
          if (self->_running && self->_runId == run) [self stopLocked];
        }
      });
    }
    return YES;
  }
}

// Call while holding the lock.
- (void)beginTask {
  _task = [_session dataTaskWithURL:_url];
  [_task resume];
}

// Call while holding the lock.
- (void)stopLocked {
  if (!_running) return;
  _running = NO;            // set first so the cancel callback is ignored
  _end = CFAbsoluteTimeGetCurrent();
  [_task cancel];
  [_session invalidateAndCancel];
  _session = nil;
}

// Call while holding the lock.
- (NSDictionary *)snapshotLocked {
  CFAbsoluteTime now = _running ? CFAbsoluteTimeGetCurrent() : _end;
  double elapsed = MAX(now - _start, 0);
  double window = now - _markTime;
  double recent = window > 0 ? ((_bytes - _markBytes) * 8.0 / window / 1e6) : 0;
  NSString *family = _remote ? ([_remote containsString:@":"] ? @"ipv6" : @"ipv4") : @"unknown";
  return @{
    @"running": @(_running),
    @"bytes": @(_bytes),
    @"seconds": @(elapsed),
    @"mbps": @(elapsed > 0 ? _bytes * 8.0 / elapsed / 1e6 : 0),
    @"recentMbps": @(recent),
    @"restarts": @(_restarts),
    @"httpStatus": @(_status),
    @"family": family,
    @"remoteAddress": _remote ?: [NSNull null],
    @"error": _lastError ?: [NSNull null],
  };
}

- (NSDictionary *)stop {
  @synchronized (self) {
    if (_start == 0) return @{@"running": @NO, @"error": @"no download was started"};
    [self stopLocked];
    return [self snapshotLocked];
  }
}

- (NSDictionary *)status {
  @synchronized (self) {
    if (_start == 0) return @{@"running": @NO, @"error": @"no download was started"};
    NSDictionary *snapshot = [self snapshotLocked];
    _markTime = CFAbsoluteTimeGetCurrent();   // the next status call measures from here
    _markBytes = _bytes;
    return snapshot;
  }
}

#pragma mark NSURLSessionDataDelegate

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask
didReceiveResponse:(NSURLResponse *)response
 completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
  NSInteger code = ((NSHTTPURLResponse *)response).statusCode;
  @synchronized (self) {
    if (dataTask == _task) {
      _status = code;
      if (code < 200 || code >= 300) {
        _lastError = [NSString stringWithFormat:@"HTTP %ld", (long)code];
        completionHandler(NSURLSessionResponseCancel);   // don't download the error page
        return;
      }
      _lastError = nil;                                  // healthy again, clear old errors
    }
  }
  completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
  @synchronized (self) { _bytes += data.length; }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)metrics {
  NSString *address = metrics.transactionMetrics.lastObject.remoteAddress;
  if (address) {
    @synchronized (self) { _remote = address; }
  }
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
didCompleteWithError:(NSError *)error {
  @synchronized (self) {
    if (!_running || task != _task) return;     // we stopped it ourselves
    if (error) {
      if (error.code != NSURLErrorCancelled) _lastError = error.localizedDescription;
      NSInteger run = _runId;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                     dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @synchronized (self) {
          if (self->_running && self->_runId == run) [self beginTask];
        }
      });
    } else {
      _restarts++;                              // file finished, go round again
      [self beginTask];
    }
  }
}

@end

#pragma mark - Routes

@implementation FBNetworkCheckCommands

+ (NSArray *)routes {
  return @[
    [[FBRoute POST:@"/wda/networkCheck"] respondWithTarget:self action:@selector(handleNetworkCheck:)],
    [[FBRoute POST:@"/wda/networkCheck"].withoutSession respondWithTarget:self action:@selector(handleNetworkCheck:)],
    [[FBRoute POST:@"/wda/downloadStart"] respondWithTarget:self action:@selector(handleDownloadStart:)],
    [[FBRoute POST:@"/wda/downloadStart"].withoutSession respondWithTarget:self action:@selector(handleDownloadStart:)],
    [[FBRoute POST:@"/wda/downloadStop"] respondWithTarget:self action:@selector(handleDownloadStop:)],
    [[FBRoute POST:@"/wda/downloadStop"].withoutSession respondWithTarget:self action:@selector(handleDownloadStop:)],
    [[FBRoute GET:@"/wda/downloadStatus"] respondWithTarget:self action:@selector(handleDownloadStatus:)],
    [[FBRoute GET:@"/wda/downloadStatus"].withoutSession respondWithTarget:self action:@selector(handleDownloadStatus:)],
  ];
}

+ (BOOL)isHTTPURL:(NSURL *)url {
  return url && ([url.scheme isEqualToString:@"https"] || [url.scheme isEqualToString:@"http"]);
}

+ (id<FBResponsePayload>)handleNetworkCheck:(FBRouteRequest *)request {
  NSString *urlString = request.arguments[@"url"] ?: @"https://fast.com";
  NSNumber *timeout = request.arguments[@"timeout"] ?: @10;
  NSURL *url = [NSURL URLWithString:urlString];
  if (![self isHTTPURL:url]) {
    return FBResponseWithObject(@{@"ok": @NO, @"error": @"url must be http or https"});
  }

  FBNetworkCheckDelegate *delegate = [FBNetworkCheckDelegate new];
  NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
  config.timeoutIntervalForRequest = timeout.doubleValue;
  NSURLSession *session = [NSURLSession sessionWithConfiguration:config
                                                        delegate:delegate
                                                   delegateQueue:[NSOperationQueue new]];

  __block NSInteger status = 0;
  __block NSString *error = nil;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);

  [[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *resp, NSError *err) {
    if (err) { error = err.localizedDescription; }
    else { status = ((NSHTTPURLResponse *)resp).statusCode; }
    dispatch_semaphore_signal(done);
  }] resume];

  dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW,
                          (int64_t)((timeout.doubleValue + 2) * NSEC_PER_SEC)));
  [session finishTasksAndInvalidate];

  NSString *remote = delegate.remoteAddress;
  NSString *family = remote ? ([remote containsString:@":"] ? @"ipv6" : @"ipv4") : @"unknown";

  return FBResponseWithObject(@{
    @"ok": @(status >= 200 && status < 400),
    @"status": @(status),
    @"family": family,
    @"remoteAddress": remote ?: [NSNull null],
    @"localAddress": delegate.localAddress ?: [NSNull null],
    @"seconds": @(delegate.duration),
    @"error": error ?: [NSNull null],
  });
}

+ (id<FBResponsePayload>)handleDownloadStart:(FBRouteRequest *)request {
  NSURL *url = [NSURL URLWithString:request.arguments[@"url"] ?: @""];
  if (![self isHTTPURL:url]) {
    return FBResponseWithObject(@{@"ok": @NO, @"error": @"url must be http or https"});
  }
  double maxSeconds = [request.arguments[@"maxSeconds"] doubleValue];
  BOOL started = [[FBDownloadManager shared] startWithURL:url maxSeconds:maxSeconds];
  return FBResponseWithObject(@{
    @"ok": @(started),
    @"error": started ? [NSNull null] : @"a download is already running",
  });
}

+ (id<FBResponsePayload>)handleDownloadStop:(FBRouteRequest *)request {
  return FBResponseWithObject([[FBDownloadManager shared] stop]);
}

+ (id<FBResponsePayload>)handleDownloadStatus:(FBRouteRequest *)request {
  return FBResponseWithObject([[FBDownloadManager shared] status]);
}

@end
