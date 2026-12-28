FROM ruby:4.0.10-slim

ARG APP_NAME=phishin

ENV APP_NAME=${APP_NAME} \
    INSTALL_PATH=/${APP_NAME} \
    IN_DOCKER=true

# Install system dependencies
RUN apt-get update -qq && \
    apt-get install -y \
      build-essential \
      chromium-driver \
      curl \
      git \
      libpq-dev \
      libsndfile-dev \
      memcached \
      shared-mime-info \
      imagemagick \
      libmagickwand-dev \
      libjpeg-dev \
      libyaml-dev \
      lame \
      libarchive-tools \
      mp3gain \
    && apt-get clean

# ffmpeg 8.1 rather than Debian's 7.x. The two differ in ways that change
# audio output: 7.x reports a LAME-gapless file's untrimmed duration while its
# own decoder yields the trimmed one, and it leaves ~18ms of encoder padding
# decodable where 8.x trims it. TrackMergeService measures both, so a version
# split between development and production produced different merges from the
# same inputs.
#
# Pinned to a month-end build, which upstream keeps for about two years. Daily
# builds are deleted after two weeks. Keep in step with .github/workflows/rspec.yml.
ARG FFMPEG_RELEASE=autobuild-2026-11-30-12-45
ARG FFMPEG_BUILD=ffmpeg-n8.1.3-1018-g945159fc5b-linux64-gpl-8.1
ARG FFMPEG_SHA256=3bd3f0fbc19de29dc1ab395ca8539cd4f202d6a95be6a7ff7a8e2ddb966f92da
RUN curl -fsSL -o /tmp/ffmpeg.tar.xz \
      "https://github.com/BtbN/FFmpeg-Builds/releases/download/${FFMPEG_RELEASE}/${FFMPEG_BUILD}.tar.xz" && \
    echo "${FFMPEG_SHA256}  /tmp/ffmpeg.tar.xz" | sha256sum -c - && \
    tar -xJf /tmp/ffmpeg.tar.xz -C /tmp && \
    install -m 755 /tmp/${FFMPEG_BUILD}/bin/ffmpeg /usr/local/bin/ffmpeg && \
    install -m 755 /tmp/${FFMPEG_BUILD}/bin/ffprobe /usr/local/bin/ffprobe && \
    rm -rf /tmp/ffmpeg.tar.xz /tmp/${FFMPEG_BUILD} && \
    ffmpeg -version | head -1

# Install Node and Yarn
RUN curl -fsSL https://deb.nodesource.com/setup_22.x | bash - && \
    apt-get install -y nodejs
RUN npm install -g yarn

WORKDIR $INSTALL_PATH

COPY Gemfile Gemfile.lock ./
RUN gem install bundler && bundle install

COPY package.json yarn.lock ./
RUN yarn install

COPY . .

EXPOSE 3000
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]
