#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <Foundation/Foundation.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        size_t size = 1024;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef c = CGBitmapContextCreate(NULL, size, size, 8, size * 4, space,
                                                kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(space);
        CGContextSetRGBFillColor(c, 0.10, 0.35, 0.82, 1.0);
        CGContextFillRect(c, CGRectMake(0, 0, size, size));
        CGContextSetRGBFillColor(c, 1, 1, 1, 1);
        CGContextFillRect(c, CGRectMake(250, 390, 155, 245));
        CGContextMoveToPoint(c, 405, 390);
        CGContextAddLineToPoint(c, 625, 245);
        CGContextAddLineToPoint(c, 625, 780);
        CGContextAddLineToPoint(c, 405, 635);
        CGContextClosePath(c);
        CGContextFillPath(c);
        CGContextSetRGBStrokeColor(c, 1, 1, 1, 1);
        CGContextSetLineWidth(c, 42);
        CGContextAddArc(c, 610, 512, 205, -0.85, 0.85, 0);
        CGContextStrokePath(c);
        CGContextSetLineWidth(c, 34);
        CGContextAddArc(c, 610, 512, 330, -0.72, 0.72, 0);
        CGContextStrokePath(c);
        CGImageRef image = CGBitmapContextCreateImage(c);
        CGContextRelease(c);
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
                                                                              CFSTR("public.png"), 1, NULL);
        CGImageDestinationAddImage(destination, image, NULL);
        CGImageDestinationFinalize(destination);
        CFRelease(destination);
        CGImageRelease(image);
    }
    return 0;
}
