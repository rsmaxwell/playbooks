multibranchPipelineJob('paho-java-pipeline') {
    branchSources {
        git {
            id = 'paho-java-pipeline'
            remote('https://github.com/rsmaxwell/paho-java-pipeline.git')
        }
    }
}
