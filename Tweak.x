#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#define COOKIE_PATH @"/var/jb/var/mobile/Library/AutoTouch/Scripts/cookie.txt"
#define LOG_PATH    @"/var/jb/var/mobile/Library/AutoTouch/Scripts/log.txt"
#define LOG_MAX_LINE 1000

#pragma mark - LOG

static void trimLogIfNeeded(void) {
    NSString *content = [NSString stringWithContentsOfFile:LOG_PATH encoding:NSUTF8StringEncoding error:nil];
    if (!content) return;
    NSArray *lines = [content componentsSeparatedByString:@"\n"];
    if (lines.count <= LOG_MAX_LINE) return;
    NSArray *keep = [lines subarrayWithRange:NSMakeRange(lines.count - LOG_MAX_LINE, LOG_MAX_LINE)];
    [[keep componentsJoinedByString:@"\n"] writeToFile:LOG_PATH atomically:NO encoding:NSUTF8StringEncoding error:nil];
}

static void logLine(NSString *line) {
    NSString *out = [line stringByAppendingString:@"\n"];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:LOG_PATH];
    if (!fh) {
        [out writeToFile:LOG_PATH atomically:NO encoding:NSUTF8StringEncoding error:nil];
    } else {
        [fh seekToEndOfFile];
        [fh writeData:[out dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
    trimLogIfNeeded();
}

#pragma mark - WRITE COOKIE FILE

static void writeCookieFile(NSString *cookieStr) {
    if (!cookieStr || cookieStr.length == 0) return;
    
    // Use NSFileHandle de truncate va ghi (atomically:NO de tranh sandbox issues)
    NSError *err = nil;
    BOOL ok = [cookieStr writeToFile:COOKIE_PATH 
                          atomically:NO 
                            encoding:NSUTF8StringEncoding 
                               error:&err];
    if (!ok && err) {
        logLine([NSString stringWithFormat:@"[ERROR] write fail: %@", err.localizedDescription]);
    }
}

#pragma mark - GET COOKIES FROM SHARED STORAGE (PERIODIC)

static NSString *g_lastCookie = nil;

static void scanAndExportCookies(void) {
    @autoreleasepool {
        NSHTTPCookieStorage *storage = [NSHTTPCookieStorage sharedHTTPCookieStorage];
        NSArray<NSHTTPCookie *> *cookies = [storage cookies];
        
        if (!cookies || cookies.count == 0) return;
        
        NSString *c_user = nil, *xs = nil, *fr = nil, *datr = nil;
        
        for (NSHTTPCookie *cookie in cookies) {
            // Chi lay cookie cua facebook.com
            if (![cookie.domain containsString:@"facebook.com"]) continue;
            
            if ([cookie.name isEqualToString:@"c_user"]) c_user = cookie.value;
            else if ([cookie.name isEqualToString:@"xs"]) xs = cookie.value;
            else if ([cookie.name isEqualToString:@"fr"]) fr = cookie.value;
            else if ([cookie.name isEqualToString:@"datr"]) datr = cookie.value;
        }
        
        if (!c_user || c_user.length == 0) return;
        
        // Format giong rootful: c_user=...; xs=...; fr=...; datr=...
        NSMutableString *result = [NSMutableString string];
        if (c_user) [result appendFormat:@"c_user=%@;", c_user];
        if (xs)     [result appendFormat:@" xs=%@;", xs];
        if (fr)     [result appendFormat:@" fr=%@;", fr];
        if (datr)   [result appendFormat:@" datr=%@", datr];
        
        NSString *finalCookie = [result copy];
        
        // Chi ghi neu cookie thay doi (tranh ghi lien tuc)
        if (g_lastCookie && [g_lastCookie isEqualToString:finalCookie]) return;
        
        g_lastCookie = finalCookie;
        writeCookieFile(finalCookie);
        logLine(@"[SCAN] cookie exported");
    }
}

#pragma mark - BACKGROUND SCAN TIMER

static void startBackgroundScan(void) {
    dispatch_queue_t queue = dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, 
                              dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC),
                              5 * NSEC_PER_SEC, 
                              1 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(timer, ^{
        scanAndExportCookies();
    });
    dispatch_resume(timer);
    
    // Quan trong: giu reference, khong cho timer bi release
    static dispatch_source_t g_timer __attribute__((unused)) = nil;
    g_timer = timer;
}

#pragma mark - HOOK setCookie (giu nguyen logic cu, fallback)

%hook NSHTTPCookieStorage

- (void)setCookie:(NSHTTPCookie *)cookie {
    %orig;
    
    if (!cookie.name) return;
    
    // Trigger scan ngay khi co cookie c_user/xs/fr/datr moi
    if ([cookie.name isEqualToString:@"c_user"] ||
        [cookie.name isEqualToString:@"xs"] ||
        [cookie.name isEqualToString:@"fr"] ||
        [cookie.name isEqualToString:@"datr"]) {
        
        if (cookie.value.length > 0) {
            logLine([NSString stringWithFormat:@"[HOOK] setCookie: %@", cookie.name]);
            
            // Delay 100ms cho het cac cookie khac duoc set
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), 
                          dispatch_get_main_queue(), ^{
                scanAndExportCookies();
            });
        }
    }
}

- (void)deleteCookie:(NSHTTPCookie *)cookie {
    %orig;
    if ([cookie.name isEqualToString:@"c_user"]) {
        logLine(@"[INFO] deleteCookie c_user - ignored");
    }
}

%end

#pragma mark - HOOK NSURLSession (chan response co Set-Cookie header)

%hook NSURLSession

- (NSURLSessionDataTask *)dataTaskWithRequest:(NSURLRequest *)request 
                            completionHandler:(void (^)(NSData *, NSURLResponse *, NSError *))completionHandler {
    
    void (^newHandler)(NSData *, NSURLResponse *, NSError *) = ^(NSData *data, NSURLResponse *response, NSError *error) {
        // Xu ly Set-Cookie header tu response
        if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
            NSHTTPURLResponse *httpResp = (NSHTTPURLResponse *)response;
            NSString *setCookie = httpResp.allHeaderFields[@"Set-Cookie"];
            
            if (setCookie && [setCookie containsString:@"c_user"]) {
                // Trigger scan
                dispatch_async(dispatch_get_main_queue(), ^{
                    scanAndExportCookies();
                });
            }
        }
        
        if (completionHandler) completionHandler(data, response, error);
    };
    
    return %orig(request, newHandler);
}

%end

#pragma mark - LOGOUT URL (RESET DISABLED)

%hook NSURLRequest

- (NSURL *)URL {
    NSURL *url = %orig;
    if ([[url absoluteString] containsString:@"logout"]) {
        logLine(@"[INFO] logout URL detected - ignored");
    }
    return url;
}

%end

#pragma mark - CONSTRUCTOR

%ctor {
    @autoreleasepool {
        NSString *bundle = [[NSBundle mainBundle] bundleIdentifier];
        if (![bundle isEqualToString:@"com.facebook.Facebook"]) return;
        
        logLine(@"[fbhook v24] LOADED - PERIODIC SCAN MODE");
        
        // Doi 5s cho Facebook khoi tao cookie storage roi bat dau scan
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 
                      dispatch_get_main_queue(), ^{
            startBackgroundScan();
            // Scan ngay lan dau
            scanAndExportCookies();
        });
    }
}
