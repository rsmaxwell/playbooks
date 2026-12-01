multibranchPipelineJob('diaries-reader-pipeline') {
    branchSources {
        git {
            id = 'diaries-reader-pipeline'
            remote('https://github.com/rsmaxwell/diaries-reader-pipeline.git')
        }
    }
}
