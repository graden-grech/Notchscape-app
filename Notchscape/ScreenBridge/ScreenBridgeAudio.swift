import Foundation
import AVFoundation

@MainActor
final class SBWindowsAudioPlayer {
    private var engine:AVAudioEngine?
    private var node:AVAudioPlayerNode?
    private var format:AVAudioFormat?
    private var queued=0
    private var generation=UUID()
    nonisolated static func validFrame(_ data:Data,rate:Int,channels:Int)->Bool {
        guard (8000...192000).contains(rate),(1...2).contains(channels),!data.isEmpty,data.count<=8192 else{return false}
        return data.count%(channels*2)==0 && data.count/(channels*2)<=max(1,rate/50)
    }
    func stop() {
        generation=UUID();queued=0
        node?.stop();engine?.stop();node=nil;engine=nil;format=nil
    }
    func play(_ data:Data,rate:Int,channels:Int) {
        guard Self.validFrame(data,rate:rate,channels:channels) else{return}
        if format?.sampleRate != Double(rate) || format?.channelCount != AVAudioChannelCount(channels) || engine?.isRunning != true {
            stop()
            guard let f=AVAudioFormat(standardFormatWithSampleRate:Double(rate),channels:AVAudioChannelCount(channels)) else{return}
            let e=AVAudioEngine(),p=AVAudioPlayerNode()
            e.attach(p);e.connect(p,to:e.mainMixerNode,format:f)
            // Conservative initial gain, independent of system volume.
            p.volume=0.65
            do {try e.start()} catch {return}
            engine=e;node=p;format=f;p.play()
        }
        guard queued<8,let format,let node else{return}
        let count=data.count/(channels*2)
        guard let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count)),let output=buffer.floatChannelData else{return}
        buffer.frameLength=AVAudioFrameCount(count)
        data.withUnsafeBytes { raw in
            for frame in 0..<count {
                for channel in 0..<channels {
                    let index=(frame*channels+channel)*2
                    let sample=Int16(bitPattern:UInt16(raw[index]) | UInt16(raw[index+1])<<8)
                    output[channel][frame]=Float(sample)/32768
                }
            }
        }
        queued+=1;let current=generation
        node.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack){[weak self] _ in
            Task{@MainActor in
                guard let self,self.generation==current else{return}
                self.queued=max(0,self.queued-1)
            }
        }
    }
}
