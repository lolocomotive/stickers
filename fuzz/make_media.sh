#!/bin/sh
# Creates the files in fuzz/media, which the fuzzers start from. They are kept in the repository, so this is only
# needed to change them. Requires ffmpeg.
set -e
cd "$(dirname "$0")/media"
ff() { ffmpeg -y -loglevel error "$@"; }
video() { echo "testsrc2=size=$1:rate=$2:duration=$3"; }

# Images
ff -f lavfi -i "$(video 640x480 1 1)" -frames:v 1 landscape.png
ff -f lavfi -i "$(video 480x1280 1 1)" -frames:v 1 portrait.jpg
ff -f lavfi -i "color=red:size=1x1" -frames:v 1 pixel.png
ff -f lavfi -i "gradients=size=2000x3:duration=1" -frames:v 1 thin.png
ff -f lavfi -i "color=blue:size=4000x3000" -frames:v 1 large.jpg
ff -f lavfi -i "$(video 300x300 1 1)" -vf "format=rgba,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':a='X*255/W'" \
    -frames:v 1 transparent.png
ff -f lavfi -i "$(video 512x512 1 1)" -frames:v 1 -c:v libwebp still.webp
ff -f lavfi -i "$(video 101x57 1 1)" -frames:v 1 odd.bmp

# Animations
ff -f lavfi -i "$(video 160x120 10 1.5)" animated.gif
ff -f lavfi -i "$(video 32x32 5 0.6)" small.gif
ff -f lavfi -i "color=green:size=33x7" -frames:v 1 single_frame.gif
ff -f lavfi -i "$(video 40x40 40 6)" -vf "format=rgba,colorkey=black:0.3" long.gif
ff -f lavfi -i "$(video 512x512 8 1)" -c:v libwebp_anim -q:v 30 -loop 0 animated.webp
ff -f lavfi -i "$(video 48x32 5 0.6)" -c:v libwebp_anim -loop 0 small.webp

# Videos
sine="sine=frequency=440:sample_rate=44100"
h264="-c:v libx264 -preset slow -crf 32 -pix_fmt yuv420p"
ff -f lavfi -i "$(video 320x240 30 4)" -f lavfi -i "$sine:duration=4" $h264 -c:a aac -b:a 32k sound.mp4
ff -f lavfi -i "$(video 180x320 24 12)" $h264 silent_long.mp4
ff -f lavfi -i "$(video 320x240 30 2)" $h264 upright.mp4
ff -display_rotation 90 -i upright.mp4 -c copy rotated.mp4
rm upright.mp4
ff -f lavfi -i "$(video 130x98 30 1)" -frames:v 1 $h264 single_frame.mp4
ff -f lavfi -i "$(video 200x200 60 2)" -f lavfi -i "$sine:duration=2" -c:v libvpx-vp9 -crf 45 -b:v 0 -c:a libopus \
    -b:a 24k vp9.webm
ff -f lavfi -i "$sine:duration=2" -c:a aac -b:a 32k no_video.mp4

# Sounds
ff -f lavfi -i "$sine:duration=25" -c:a libmp3lame -b:a 32k long.mp3
ff -f lavfi -i "$sine:duration=1" -ac 2 -ar 48000 -c:a libopus -b:a 24k short.ogg
ff -f lavfi -i "$sine:duration=0.3" -ar 8000 tiny.wav
